import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:si_hemat/app/providers.dart';
import 'package:si_hemat/app/theme/app_theme.dart';
import 'package:si_hemat/app/widgets/scope_indicator_bar.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/utils/category_icons.dart';
import 'package:si_hemat/core/utils/currency_formatter.dart';
import 'package:si_hemat/core/utils/date_formatter.dart';
import 'package:si_hemat/features/transactions/transaction_service.dart';

enum _ArchiveFilter { all, restorable, expired }

class TransactionArchiveScreen extends ConsumerStatefulWidget {
  const TransactionArchiveScreen({super.key});

  @override
  ConsumerState<TransactionArchiveScreen> createState() =>
      _TransactionArchiveScreenState();
}

class _TransactionArchiveScreenState
    extends ConsumerState<TransactionArchiveScreen> {
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  _ArchiveFilter _filter = _ArchiveFilter.all;
  bool _selectionMode = false;
  final Set<String> _selectedIds = <String>{};
  bool _busy = false;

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
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelect(String id) {
    setState(() {
      if (!_selectedIds.remove(id)) {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _restoreSingle(TransactionWithDetails item) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(transactionServiceProvider)
          .restoreTransaction(item.transaction.id);
      if (!mounted) return;
      final title = item.transaction.merchant?.isNotEmpty == true
          ? item.transaction.merchant!
          : (item.category?.name ?? 'Transaksi');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '"$title" berhasil diaktifkan kembali ke Riwayat Transaksi.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Bad state: ', '')),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBulk(List<String> ids) async {
    if (ids.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final res =
          await ref.read(transactionServiceProvider).restoreTransactionsBulk(ids);
      if (!mounted) return;
      _exitSelectionMode();
      final skippedNote = res.expiredSkippedCount > 0
          ? ' (${res.expiredSkippedCount} dilewati karena sudah kedaluwarsa)'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${res.restoredCount} transaksi berhasil diaktifkan kembali$skippedNote.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengaktifkan transaksi: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openRetentionDialog(int currentDays) async {
    final chosen = await showArchiveRetentionDialog(
      context,
      currentDays: currentDays,
    );
    if (chosen == null || !mounted) return;
    await ref.read(archiveRetentionDaysProvider.notifier).setDays(chosen);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Batas waktu pemulihan arsip diatur ke $chosen hari.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final archivedAsync = ref.watch(archivedTransactionsProvider);
    final retentionDays = ref.watch(archiveRetentionDaysProvider);
    final hideBalance = ref.watch(hideBalanceProvider);
    final now = DateTime.now();

    final allItems = archivedAsync.value ?? const <TransactionWithDetails>[];
    final needle = _searchQuery.trim().toLowerCase();

    bool matchesSearch(TransactionWithDetails item) {
      if (needle.isEmpty) return true;
      final tx = item.transaction;
      final haystack = [
        tx.merchant ?? '',
        tx.note ?? '',
        item.category?.name ?? '',
        item.wallet?.name ?? '',
        item.toWallet?.name ?? '',
        item.member?.name ?? '',
      ].join(' ').toLowerCase();
      return haystack.contains(needle);
    }

    final searched = allItems.where(matchesSearch).toList();
    final restorableAll = searched
        .where(
          (e) => !TransactionService.isArchiveExpired(
            e.transaction,
            retentionDays: retentionDays,
            now: now,
          ),
        )
        .toList();
    final expiredAll = searched
        .where(
          (e) => TransactionService.isArchiveExpired(
            e.transaction,
            retentionDays: retentionDays,
            now: now,
          ),
        )
        .toList();

    final displayed = switch (_filter) {
      _ArchiveFilter.all => searched,
      _ArchiveFilter.restorable => restorableAll,
      _ArchiveFilter.expired => expiredAll,
    };

    final visibleRestorableIds = displayed
        .where(
          (e) => !TransactionService.isArchiveExpired(
            e.transaction,
            retentionDays: retentionDays,
            now: now,
          ),
        )
        .map((e) => e.transaction.id)
        .toList();

    final selectedRestorableIds = visibleRestorableIds
        .where(_selectedIds.contains)
        .toList();
    final allRestorableSelected = visibleRestorableIds.isNotEmpty &&
        selectedRestorableIds.length == visibleRestorableIds.length;

    return Scaffold(
      appBar: _selectionMode
          ? AppBar(
              leading: IconButton(
                tooltip: 'Batal pilih',
                icon: const Icon(Icons.close_rounded),
                onPressed: _busy ? null : _exitSelectionMode,
              ),
              title: Text('${selectedRestorableIds.length} dipilih'),
              actions: [
                TextButton(
                  onPressed: visibleRestorableIds.isEmpty || _busy
                      ? null
                      : () {
                          setState(() {
                            if (allRestorableSelected) {
                              _selectedIds.removeAll(visibleRestorableIds);
                            } else {
                              _selectedIds.addAll(visibleRestorableIds);
                            }
                          });
                        },
                  child: Text(
                    allRestorableSelected ? 'Batal Semua' : 'Pilih Semua',
                  ),
                ),
              ],
            )
          : AppBar(
              title: const Text('Panel Arsip Transaksi'),
              actions: [
                if (restorableAll.isNotEmpty)
                  IconButton(
                    tooltip: 'Pilih Banyak (Aktifkan Massal)',
                    icon: const Icon(Icons.checklist_rounded),
                    onPressed: () => _enterSelectionMode(),
                  ),
                IconButton(
                  tooltip: 'Atur Batas Hari Arsip',
                  icon: const Icon(Icons.tune_rounded),
                  onPressed: () => _openRetentionDialog(retentionDays),
                ),
              ],
            ),
      bottomNavigationBar: _selectionMode
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: BoxDecoration(
                  color: theme.scaffoldBackgroundColor,
                  border: Border(
                    top: BorderSide(color: colors.outlineVariant),
                  ),
                ),
                child: FilledButton.icon(
                  onPressed: (selectedRestorableIds.isEmpty || _busy)
                      ? null
                      : () => _restoreBulk(selectedRestorableIds),
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.restore_rounded),
                  label: Text(
                    _busy
                        ? 'Mengaktifkan...'
                        : 'Aktifkan Kembali (${selectedRestorableIds.length} Transaksi)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            )
          : null,
      body: Column(
        children: [
          const ScopeIndicatorBar(),

          // Retention Policy Banner
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Card(
              color: colors.primaryContainer.withValues(alpha: 0.42),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                child: Row(
                  children: [
                    Icon(
                      Icons.history_toggle_off_rounded,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Batas pemulihan arsip: $retentionDays hari. Transaksi yang dihapus lebih dari $retentionDays hari terkunci dan tidak dapat diaktifkan kembali.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _openRetentionDialog(retentionDays),
                      child: const Text('Ubah'),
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
                hintText: 'Cari transaksi terhapus...',
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
              ),
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
          ),
          const SizedBox(height: 8),

          // Filter Chips: Semua / Bisa Dipulihkan / Kedaluwarsa
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                ChoiceChip(
                  label: Text('Semua (${searched.length})'),
                  selected: _filter == _ArchiveFilter.all,
                  onSelected: (_) =>
                      setState(() => _filter = _ArchiveFilter.all),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text('Bisa Dipulihkan (${restorableAll.length})'),
                  selected: _filter == _ArchiveFilter.restorable,
                  onSelected: (_) =>
                      setState(() => _filter = _ArchiveFilter.restorable),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text('Kedaluwarsa (${expiredAll.length})'),
                  selected: _filter == _ArchiveFilter.expired,
                  onSelected: (_) =>
                      setState(() => _filter = _ArchiveFilter.expired),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          if (_busy) const LinearProgressIndicator(),

          // Archived List
          Expanded(
            child: archivedAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Gagal memuat arsip: $e')),
              data: (_) {
                if (displayed.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.inventory_2_outlined,
                            size: 52,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            allItems.isEmpty
                                ? 'Arsip Transaksi Kosong'
                                : 'Tidak ada arsip yang cocok',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            allItems.isEmpty
                                ? 'Transaksi yang Anda hapus akan tampil di sini dan dapat diaktifkan kembali dalam $retentionDays hari.'
                                : 'Coba ubah filter status arsip atau kata kunci pencarian.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                  itemCount: displayed.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final item = displayed[index];
                    final tx = item.transaction;
                    final expired = TransactionService.isArchiveExpired(
                      tx,
                      retentionDays: retentionDays,
                      now: now,
                    );
                    final remainingLabel =
                        TransactionService.formatArchiveRemaining(
                      tx,
                      retentionDays: retentionDays,
                      now: now,
                    );
                    final deletedAt = TransactionService.deletedAtOf(tx);
                    final deletedAtStr =
                        DateFormat('dd MMM yyyy HH:mm', 'id_ID').format(deletedAt);

                    return _ArchivedTransactionCard(
                      item: item,
                      hideBalance: hideBalance,
                      expired: expired,
                      remainingLabel: remainingLabel,
                      deletedAtLabel: deletedAtStr,
                      selectionMode: _selectionMode,
                      selected: _selectedIds.contains(tx.id),
                      busy: _busy,
                      onLongPress: (!expired && !_selectionMode)
                          ? () => _enterSelectionMode(tx.id)
                          : null,
                      onToggleSelect: !expired ? () => _toggleSelect(tx.id) : null,
                      onRestore: !expired ? () => _restoreSingle(item) : null,
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ArchivedTransactionCard extends StatelessWidget {
  const _ArchivedTransactionCard({
    required this.item,
    required this.hideBalance,
    required this.expired,
    required this.remainingLabel,
    required this.deletedAtLabel,
    required this.selectionMode,
    required this.selected,
    required this.busy,
    this.onLongPress,
    this.onToggleSelect,
    this.onRestore,
  });

  final TransactionWithDetails item;
  final bool hideBalance;
  final bool expired;
  final String remainingLabel;
  final String deletedAtLabel;
  final bool selectionMode;
  final bool selected;
  final bool busy;
  final VoidCallback? onLongPress;
  final VoidCallback? onToggleSelect;
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final tx = item.transaction;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isTransfer = tx.type == TransactionType.transfer;
    final isIncome = tx.type == TransactionType.income;
    final incomeColor = AppTheme.incomeOf(context);
    final expenseColor = AppTheme.expenseOf(context);
    final transferColor = AppTheme.transferOf(context);
    final warningColor = AppTheme.warningOf(context);

    final Color accentColor;
    final IconData iconData;
    final String title;
    final String amountText;

    if (isTransfer) {
      accentColor = transferColor;
      iconData = Icons.swap_horiz_rounded;
      title =
          '${item.wallet?.name ?? 'Dompet'} → ${item.toWallet?.name ?? 'Dompet'}';
      amountText = CurrencyFormatter.formatIdr(tx.amount, hide: hideBalance);
    } else if (isIncome) {
      accentColor = incomeColor;
      iconData = AppIcons.forCategory(item.category?.icon);
      title = tx.merchant ?? item.category?.name ?? 'Pemasukan';
      amountText =
          CurrencyFormatter.formatSignedIdr(tx.amount, hide: hideBalance);
    } else {
      accentColor = item.category != null
          ? Color(item.category!.color)
          : expenseColor;
      iconData = AppIcons.forCategory(item.category?.icon);
      title = tx.merchant ?? item.category?.name ?? 'Pengeluaran';
      amountText =
          CurrencyFormatter.formatSignedIdr(-tx.amount, hide: hideBalance);
    }

    final txDate =
        DateTime.fromMillisecondsSinceEpoch(tx.date, isUtc: true).toLocal();
    final metaParts = <String>[
      DateFormatter.formatShortDate(txDate),
      if (!isTransfer && item.wallet != null) item.wallet!.name,
      if (!isTransfer && tx.merchant != null && item.category != null)
        item.category!.name,
      if (tx.visibility == VisibilityScope.personal) 'Pribadi',
    ];

    return Opacity(
      opacity: expired ? 0.68 : 1.0,
      child: Card(
        color: (selectionMode && selected)
            ? colors.primaryContainer.withValues(alpha: 0.35)
            : null,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onLongPress: onLongPress,
          onTap: selectionMode ? onToggleSelect : null,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (selectionMode)
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: Center(
                          child: expired
                              ? Icon(
                                  Icons.lock_outline_rounded,
                                  size: 18,
                                  color: colors.onSurfaceVariant,
                                )
                              : Checkbox(
                                  value: selected,
                                  onChanged: busy
                                      ? null
                                      : (_) => onToggleSelect?.call(),
                                ),
                        ),
                      )
                    else
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: accentColor.withValues(alpha: 0.14),
                        foregroundColor: accentColor,
                        child: Icon(iconData, size: 18),
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            metaParts.join(' • '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Dihapus: $deletedAtLabel',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      amountText,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isTransfer
                            ? transferColor
                            : (isIncome ? incomeColor : expenseColor),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: (expired ? colors.outline : warningColor)
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              expired
                                  ? Icons.lock_clock_outlined
                                  : Icons.timer_outlined,
                              size: 15,
                              color: expired
                                  ? colors.onSurfaceVariant
                                  : warningColor,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                expired
                                    ? '$remainingLabel • Terkunci'
                                    : remainingLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: expired
                                      ? colors.onSurfaceVariant
                                      : warningColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!selectionMode) ...[
                      const SizedBox(width: 10),
                      if (expired)
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(88, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          onPressed: null,
                          icon: const Icon(Icons.block_rounded, size: 16),
                          label: const Text('Terkunci'),
                        )
                      else
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(96, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          onPressed: busy ? null : onRestore,
                          icon: const Icon(Icons.restore_rounded, size: 16),
                          label: const Text('Aktifkan'),
                        ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared dialog used by both Panel Arsip and Pengaturan & Keamanan to configure
/// the archive retention limit (default 7 days, presets 3/7/14/30 or custom 1–365).
Future<int?> showArchiveRetentionDialog(
  BuildContext context, {
  required int currentDays,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _ArchiveRetentionDialog(currentDays: currentDays),
  );
}

class _ArchiveRetentionDialog extends StatefulWidget {
  const _ArchiveRetentionDialog({required this.currentDays});

  final int currentDays;

  @override
  State<_ArchiveRetentionDialog> createState() =>
      _ArchiveRetentionDialogState();
}

class _ArchiveRetentionDialogState extends State<_ArchiveRetentionDialog> {
  late final TextEditingController _ctrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.currentDays.toString());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_ctrl.text.trim());
    if (parsed == null ||
        parsed < TransactionService.minArchiveRetentionDays ||
        parsed > TransactionService.maxArchiveRetentionDays) {
      setState(
        () => _error =
            'Masukkan angka antara ${TransactionService.minArchiveRetentionDays} hingga ${TransactionService.maxArchiveRetentionDays} hari.',
      );
      return;
    }
    Navigator.pop(context, parsed);
  }

  @override
  Widget build(BuildContext context) {
    final currentParsed = int.tryParse(_ctrl.text.trim());
    return AlertDialog(
      title: const Text('Batas Waktu Arsip Transaksi'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Transaksi yang dihapus hanya bisa diaktifkan kembali sebelum melewati batas hari berikut:',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final preset in const [3, 7, 14, 30])
                ChoiceChip(
                  label: Text(preset == 7 ? '7 hari (Default)' : '$preset hari'),
                  selected: currentParsed == preset,
                  onSelected: (_) {
                    setState(() {
                      _ctrl.text = preset.toString();
                      _error = null;
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: 'Custom Batas Hari (1–365)',
              suffixText: 'hari',
              errorText: _error,
            ),
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(96, 42)),
          onPressed: _submit,
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}
