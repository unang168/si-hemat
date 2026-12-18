import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:si_hemat/app/providers.dart';
import 'package:si_hemat/app/theme/app_theme.dart';
import 'package:si_hemat/app/widgets/scope_indicator_bar.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/utils/currency_formatter.dart';
import 'package:si_hemat/core/utils/date_formatter.dart';
import 'package:si_hemat/features/transactions/transaction_list_tile.dart';

class TransactionsTab extends ConsumerStatefulWidget {
  const TransactionsTab({super.key});

  @override
  ConsumerState<TransactionsTab> createState() => _TransactionsTabState();
}

class _TransactionsTabState extends ConsumerState<TransactionsTab> {
  final _searchCtrl = TextEditingController();
  bool _selectionMode = false;
  final Set<String> _selectedIds = <String>{};
  bool _bulkBusy = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _enterSelectionMode([String? initialId]) {
    setState(() {
      _selectionMode = true;
      if (initialId != null) _selectedIds.add(initialId);
    });
    ref.read(transactionSelectionActiveProvider.notifier).setActive(true);
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
    ref.read(transactionSelectionActiveProvider.notifier).setActive(false);
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selectedIds.remove(id)) {
        _selectedIds.add(id);
      }
    });
  }

  void _toggleSelectAll(List<TransactionWithDetails> visibleItems) {
    final visibleIds = visibleItems.map((e) => e.transaction.id).toSet();
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedIds.contains);
    setState(() {
      if (allSelected) {
        _selectedIds.removeAll(visibleIds);
      } else {
        _selectedIds.addAll(visibleIds);
      }
    });
  }

  void _toggleSelectDay(_DayGroup group) {
    final dayIds = group.items.map((e) => e.transaction.id).toSet();
    final allSelected =
        dayIds.isNotEmpty && dayIds.every(_selectedIds.contains);
    setState(() {
      if (allSelected) {
        _selectedIds.removeAll(dayIds);
      } else {
        _selectedIds.addAll(dayIds);
      }
    });
  }

  Future<void> _deleteWithUndo(TransactionWithDetails item) async {
    final service = ref.read(transactionServiceProvider);
    final retentionDays = ref.read(archiveRetentionDaysProvider);
    await service.deleteTransaction(item.transaction.id);
    if (!mounted) return;

    final title = item.transaction.merchant?.isNotEmpty == true
        ? item.transaction.merchant!
        : (item.category?.name ?? 'Transaksi');

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '"$title" (${CurrencyFormatter.formatIdr(item.transaction.amount)}) dipindahkan ke Arsip (batas $retentionDays hari).',
          ),
          action: SnackBarAction(
            label: 'Urungkan',
            onPressed: () {
              service.restoreTransaction(
                item.transaction.id,
                enforceRetention: false,
              );
            },
          ),
        ),
      );
  }

  Future<void> _bulkRemove(List<String> ids) async {
    if (ids.isEmpty || _bulkBusy) return;
    final retentionDays = ref.read(archiveRetentionDaysProvider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Hapus ${ids.length} Transaksi?'),
        content: Text(
          '${ids.length} transaksi terpilih akan dipindahkan ke Panel Arsip. Anda masih dapat mengaktifkannya kembali dalam batas waktu $retentionDays hari.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.expenseColor,
              minimumSize: const Size(96, 42),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _bulkBusy = true);
    try {
      final service = ref.read(transactionServiceProvider);
      final removedCount = await service.deleteTransactionsBulk(ids);
      if (!mounted) return;
      _exitSelectionMode();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 6),
            content: Text(
              '$removedCount transaksi dipindahkan ke Panel Arsip (batas $retentionDays hari).',
            ),
            action: SnackBarAction(
              label: 'Urungkan',
              onPressed: () {
                service.restoreTransactionsBulk(ids);
              },
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus transaksi: $e')),
      );
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  Future<void> _bulkChangeWallet(List<String> ids) async {
    if (ids.isEmpty || _bulkBusy) return;
    final allWallets = (ref.read(allWalletsWithBalanceProvider).value ?? const [])
        .map((w) => w.wallet)
        .toList();
    if (allWallets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Belum ada dompet aktif tersedia.')),
      );
      return;
    }

    final chosen = await showModalBottomSheet<Wallet>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Ganti Dompet (${ids.length} Transaksi)',
                style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 4),
              Text(
                'Pilih dompet baru untuk seluruh transaksi terpilih. Visibilitas (Keluarga/Pribadi) akan otomatis menyesuaikan dompet baru.',
                style: Theme.of(sheetCtx).textTheme.bodySmall?.copyWith(
                      color: Theme.of(sheetCtx).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 12),
              for (final w in allWallets)
                ListTile(
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: Color(w.color).withValues(alpha: 0.16),
                    foregroundColor: Color(w.color),
                    child: const Icon(
                      Icons.account_balance_wallet_outlined,
                      size: 18,
                    ),
                  ),
                  title: Text(
                    w.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    w.visibility == VisibilityScope.shared
                        ? 'Dompet Keluarga (Shared)'
                        : 'Dompet Pribadi (Personal)',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.pop(sheetCtx, w),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;

    setState(() => _bulkBusy = true);
    try {
      final res = await ref.read(transactionServiceProvider).changeWalletBulk(
            transactionIds: ids,
            newWallet: chosen,
          );
      if (!mounted) return;
      _exitSelectionMode();
      final skippedNote = res.skippedSelfTransferCount > 0
          ? ' (${res.skippedSelfTransferCount} transfer dilewati karena dompet tujuannya sama)'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${res.updatedCount} transaksi dipindahkan ke "${chosen.name}"$skippedNote.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengganti dompet: $e')),
      );
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  Future<void> _bulkChangeDate(List<String> ids) async {
    if (ids.isEmpty || _bulkBusy) return;
    final filterMonth = ref.read(transactionFilterProvider).month;
    final now = DateTime.now();
    final initialDate = DateFormatter.isSameMonth(filterMonth, now)
        ? now
        : DateTime(filterMonth.year, filterMonth.month, 1);

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(2000, 1, 1),
      lastDate: DateTime(now.year + 5, 12, 31),
      helpText: 'Ganti Tanggal (${ids.length} Transaksi)',
      cancelText: 'Batal',
      confirmText: 'Terapkan',
    );
    if (picked == null || !mounted) return;

    setState(() => _bulkBusy = true);
    try {
      final count = await ref.read(transactionServiceProvider).changeDateBulk(
            transactionIds: ids,
            targetDate: picked,
          );
      if (!mounted) return;
      _exitSelectionMode();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Tanggal $count transaksi diubah ke ${DateFormatter.formatShortDate(picked)}.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengganti tanggal: $e')),
      );
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final incomeColor = AppTheme.incomeOf(context);
    final expenseColor = AppTheme.expenseOf(context);

    final filter = ref.watch(transactionFilterProvider);
    final filterNotifier = ref.read(transactionFilterProvider.notifier);
    final txAsync = ref.watch(filteredTransactionsProvider);
    final summaryAsync = ref.watch(selectedMonthSummaryProvider);
    final members = ref.watch(familyMembersProvider).value ?? const [];
    final wallets = ref.watch(walletsWithBalanceProvider).value ?? const [];
    final hideBalance = ref.watch(hideBalanceProvider);
    final restorableArchiveCount = ref.watch(restorableArchiveCountProvider);

    final visibleItems = txAsync.value ?? const <TransactionWithDetails>[];
    final selectedVisibleIds = visibleItems
        .where((e) => _selectedIds.contains(e.transaction.id))
        .map((e) => e.transaction.id)
        .toList();
    final allVisibleSelected = visibleItems.isNotEmpty &&
        selectedVisibleIds.length == visibleItems.length;

    final isCurrentMonth = DateFormatter.isSameMonth(
      filter.month,
      DateTime.now(),
    );
    final hasExtraFilter = filter.type != 'all' ||
        filter.memberId != null ||
        filter.walletId != null ||
        filter.categoryId != null ||
        filter.searchQuery.isNotEmpty;

    return Scaffold(
      appBar: _selectionMode
          ? AppBar(
              leading: IconButton(
                tooltip: 'Tutup mode pilih',
                icon: const Icon(Icons.close_rounded),
                onPressed: _bulkBusy ? null : _exitSelectionMode,
              ),
              title: Text('${selectedVisibleIds.length} dipilih'),
              actions: [
                TextButton(
                  onPressed: visibleItems.isEmpty || _bulkBusy
                      ? null
                      : () => _toggleSelectAll(visibleItems),
                  child: Text(allVisibleSelected ? 'Batal Semua' : 'Pilih Semua'),
                ),
              ],
            )
          : AppBar(
              title: const Text('Riwayat Transaksi'),
              actions: [
                IconButton(
                  tooltip: 'Pilih Banyak (Edit / Hapus Massal)',
                  icon: const Icon(Icons.checklist_rounded),
                  onPressed: () => _enterSelectionMode(),
                ),
                IconButton(
                  tooltip: 'Panel Arsip Transaksi',
                  icon: Badge.count(
                    isLabelVisible: restorableArchiveCount > 0,
                    count: restorableArchiveCount,
                    child: const Icon(Icons.inventory_2_outlined),
                  ),
                  onPressed: () => context.push('/transactions/archive'),
                ),
                IconButton(
                  tooltip: 'Import Mutasi (PDF / Screenshot)',
                  icon: const Icon(Icons.upload_file_outlined),
                  onPressed: () => context.push('/ai-statement-import'),
                ),
                IconButton(
                  tooltip: hideBalance ? 'Tampilkan Saldo' : 'Sembunyikan Saldo',
                  icon: Icon(
                    hideBalance
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  onPressed: () => ref.read(hideBalanceProvider.notifier).toggle(),
                ),
              ],
            ),
      body: Column(
        children: [
          const ScopeIndicatorBar(),

          if (!_selectionMode) ...[
            // Month Selector + Monthly Totals Strip
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            icon: const Icon(Icons.chevron_left_rounded),
                            onPressed: filterNotifier.prevMonth,
                          ),
                          Expanded(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Flexible(
                                  child: Text(
                                    DateFormatter.formatMonthYear(filter.month),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (!isCurrentMonth) ...[
                                  const SizedBox(width: 8),
                                  ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    label: const Text('Bulan Ini'),
                                    onPressed: filterNotifier.goToCurrentMonth,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.chevron_right_rounded),
                            onPressed: filterNotifier.nextMonth,
                          ),
                        ],
                      ),
                      const Divider(height: 12),
                      summaryAsync.when(
                        loading: () => const LinearProgressIndicator(),
                        error: (_, _) => const SizedBox.shrink(),
                        data: (s) => Row(
                          children: [
                            Expanded(
                              child: _MiniStat(
                                label: 'Masuk',
                                value: CurrencyFormatter.formatCompactIdr(
                                  s.totalIncome,
                                  hide: hideBalance,
                                ),
                                color: incomeColor,
                              ),
                            ),
                            Expanded(
                              child: _MiniStat(
                                label: 'Keluar',
                                value: CurrencyFormatter.formatCompactIdr(
                                  s.totalExpense,
                                  hide: hideBalance,
                                ),
                                color: expenseColor,
                              ),
                            ),
                            Expanded(
                              child: _MiniStat(
                                label: 'Selisih',
                                value: CurrencyFormatter.formatCompactIdr(
                                  s.netCashflow,
                                  hide: hideBalance,
                                ),
                                color: s.netCashflow >= 0
                                    ? incomeColor
                                    : expenseColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Search Box
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'Cari toko, catatan, kategori, dompet...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  isDense: true,
                  suffixIcon: filter.searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded),
                          onPressed: () {
                            _searchCtrl.clear();
                            filterNotifier.setSearch('');
                          },
                        )
                      : null,
                ),
                onChanged: filterNotifier.setSearch,
              ),
            ),
            const SizedBox(height: 8),

            // Type + Wallet + Member Filter Chips
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  if (hasExtraFilter) ...[
                    ActionChip(
                      avatar: const Icon(Icons.filter_alt_off_outlined, size: 16),
                      label: const Text('Reset'),
                      onPressed: () {
                        _searchCtrl.clear();
                        filterNotifier.clearFilters();
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                  _FilterChip(
                    label: 'Semua',
                    selected: filter.type == 'all',
                    onTap: () => filterNotifier.setType('all'),
                  ),
                  const SizedBox(width: 8),
                  _FilterChip(
                    label: 'Pengeluaran',
                    selected: filter.type == TransactionType.expense,
                    onTap: () => filterNotifier.setType(TransactionType.expense),
                  ),
                  const SizedBox(width: 8),
                  _FilterChip(
                    label: 'Pemasukan',
                    selected: filter.type == TransactionType.income,
                    onTap: () => filterNotifier.setType(TransactionType.income),
                  ),
                  const SizedBox(width: 8),
                  _FilterChip(
                    label: 'Transfer',
                    selected: filter.type == TransactionType.transfer,
                    onTap: () => filterNotifier.setType(TransactionType.transfer),
                  ),
                  if (wallets.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    ...wallets.map(
                      (w) => Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilterChip(
                          avatar: const Icon(
                            Icons.account_balance_wallet_outlined,
                            size: 16,
                          ),
                          label: Text(w.wallet.name),
                          selected: filter.walletId == w.wallet.id,
                          onSelected: (selected) => filterNotifier.setWallet(
                            selected ? w.wallet.id : null,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (members.length > 1) ...[
                    const SizedBox(width: 4),
                    ...members.map(
                      (m) => Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilterChip(
                          avatar: const Icon(Icons.person_outline, size: 16),
                          label: Text(m.name),
                          selected: filter.memberId == m.id,
                          onSelected: (selected) => filterNotifier.setMember(
                            selected ? m.id : null,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
          ] else ...[
            // Subtle hint strip during multi-select mode
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: colors.primaryContainer.withValues(alpha: 0.35),
              child: Text(
                'Ketuk transaksi atau judul tanggal untuk memilih beberapa data sekaligus (${DateFormatter.formatMonthYear(filter.month)}).',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (_bulkBusy) const LinearProgressIndicator(),
          ],

          // Grouped Transaction List with Daily Subtotals, Swipe-to-Delete Undo & Multi-Select
          Expanded(
            child: txAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Gagal memuat: $e')),
              data: (items) {
                if (items.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.receipt_long_outlined,
                            size: 52,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Belum ada transaksi',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            hasExtraFilter
                                ? 'Tidak ada transaksi yang cocok dengan filter aktif. Coba reset filter atau geser bulan.'
                                : 'Catat pengeluaran, pemasukan, atau transfer pertama Anda dengan tombol "+ Catat".',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (hasExtraFilter)
                            OutlinedButton.icon(
                              onPressed: () {
                                _searchCtrl.clear();
                                filterNotifier.clearFilters();
                              },
                              icon: const Icon(Icons.filter_alt_off_outlined),
                              label: const Text('Reset Semua Filter'),
                            )
                          else
                            FilledButton.icon(
                              onPressed: () => context.push('/transaction/new'),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Catat Transaksi Pertama'),
                            ),
                        ],
                      ),
                    ),
                  );
                }

                final grouped = _groupByDay(items);
                return ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    _selectionMode ? 8 : 4,
                    16,
                    _selectionMode ? 16 : 96,
                  ),
                  itemCount: grouped.length,
                  itemBuilder: (context, index) {
                    final group = grouped[index];
                    final netFlow = group.dailyNetFlow;
                    final dayAllSelected = group.items.every(
                      (e) => _selectedIds.contains(e.transaction.id),
                    );
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: _selectionMode
                                ? () => _toggleSelectDay(group)
                                : null,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  if (_selectionMode) ...[
                                    Icon(
                                      dayAllSelected
                                          ? Icons.check_box_rounded
                                          : Icons.check_box_outline_blank_rounded,
                                      size: 18,
                                      color: dayAllSelected
                                          ? colors.primary
                                          : colors.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Expanded(
                                    child: Text(
                                      DateFormatter.formatDayHeader(group.day),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                        color: colors.onSurfaceVariant,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (group.hasCashflow)
                                    Text(
                                      CurrencyFormatter.formatSignedIdr(
                                        netFlow,
                                        hide: hideBalance,
                                      ),
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: netFlow >= 0
                                            ? incomeColor
                                            : expenseColor,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          Card(
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                for (var i = 0;
                                    i < group.items.length;
                                    i++) ...[
                                  if (i > 0) const Divider(height: 1),
                                  _buildTransactionRow(
                                    item: group.items[i],
                                    hideBalance: hideBalance,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),

          // Pinned Bottom Bulk Action Bar during Multi-Select Mode
          if (_selectionMode)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border(
                  top: BorderSide(color: colors.outlineVariant),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(64, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      onPressed: (selectedVisibleIds.isEmpty || _bulkBusy)
                          ? null
                          : () => _bulkChangeWallet(selectedVisibleIds),
                      icon: const Icon(
                        Icons.account_balance_wallet_outlined,
                        size: 16,
                      ),
                      label: const Text(
                        'Dompet',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(64, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      onPressed: (selectedVisibleIds.isEmpty || _bulkBusy)
                          ? null
                          : () => _bulkChangeDate(selectedVisibleIds),
                      icon: const Icon(Icons.calendar_month_outlined, size: 16),
                      label: const Text(
                        'Tanggal',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.expenseColor,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(64, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      onPressed: (selectedVisibleIds.isEmpty || _bulkBusy)
                          ? null
                          : () => _bulkRemove(selectedVisibleIds),
                      icon: const Icon(Icons.delete_outline_rounded, size: 16),
                      label: const Text(
                        'Hapus',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTransactionRow({
    required TransactionWithDetails item,
    required bool hideBalance,
  }) {
    final txId = item.transaction.id;
    final tile = TransactionListTile(
      item: item,
      hideBalance: hideBalance,
      selectionMode: _selectionMode,
      selected: _selectedIds.contains(txId),
      onLongPress: _selectionMode ? null : () => _enterSelectionMode(txId),
      onTap: _selectionMode
          ? () => _toggleSelected(txId)
          : () => context.push('/transaction/edit', extra: item.transaction),
    );

    if (_selectionMode) return tile;

    return Dismissible(
      key: ValueKey(txId),
      direction: DismissDirection.endToStart,
      background: Container(
        color: AppTheme.expenseColor,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Arsipkan',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(width: 6),
            Icon(Icons.delete_outline_rounded, color: Colors.white),
          ],
        ),
      ),
      onDismissed: (_) => _deleteWithUndo(item),
      child: tile,
    );
  }

  List<_DayGroup> _groupByDay(List<TransactionWithDetails> items) {
    final map = <DateTime, List<TransactionWithDetails>>{};
    for (final item in items) {
      final dt = DateTime.fromMillisecondsSinceEpoch(
        item.transaction.date,
        isUtc: true,
      ).toLocal();
      final dayKey = DateTime(dt.year, dt.month, dt.day);
      map.putIfAbsent(dayKey, () => []).add(item);
    }
    final keys = map.keys.toList()..sort((a, b) => b.compareTo(a));
    return keys.map((k) => _DayGroup(day: k, items: map[k]!)).toList();
  }
}

class _DayGroup {
  const _DayGroup({required this.day, required this.items});
  final DateTime day;
  final List<TransactionWithDetails> items;

  bool get hasCashflow => items.any(
        (e) =>
            e.transaction.type == TransactionType.income ||
            e.transaction.type == TransactionType.expense,
      );

  int get dailyNetFlow {
    var net = 0;
    for (final e in items) {
      if (e.transaction.type == TransactionType.income) {
        net += e.transaction.amount;
      } else if (e.transaction.type == TransactionType.expense) {
        net -= e.transaction.amount;
      }
    }
    return net;
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelLarge?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
    );
  }
}
