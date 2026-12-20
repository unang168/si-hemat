import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:si_hemat/app/providers.dart';
import 'package:si_hemat/app/theme/app_theme.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/utils/currency_formatter.dart';
import 'package:si_hemat/core/utils/date_formatter.dart';
import 'package:si_hemat/features/family_sync/sync_transport.dart';

class WifiSyncScreen extends ConsumerStatefulWidget {
  const WifiSyncScreen({super.key});

  @override
  ConsumerState<WifiSyncScreen> createState() => _WifiSyncScreenState();
}

class _WifiSyncScreenState extends ConsumerState<WifiSyncScreen> {
  bool _starting = true;
  bool _syncing = false;
  String? _error;
  String? _lastResultBanner;
  List<SyncPeerInfo> _discovered = const [];
  StreamSubscription<List<SyncPeerInfo>>? _peersSub;
  StreamSubscription<SyncRunResult>? _incomingSub;

  @override
  void initState() {
    super.initState();
    _startSyncHost();
  }

  Future<void> _startSyncHost() async {
    final service = ref.read(wifiLanSyncServiceProvider);
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      _peersSub = service.discoveredPeers.listen((list) {
        if (mounted) setState(() => _discovered = list);
      });
      _incomingSub = service.incomingSyncEvents.listen((res) {
        final fam = ref.read(activeFamilyProvider).value;
        if (fam != null) {
          ref
              .read(billNotificationServiceProvider)
              .rescheduleAllForFamily(fam.id);
        }
        if (!mounted) return;
        setState(() {
          _lastResultBanner =
              'Menerima sync dari ${res.peerName}: ${res.receivedApplied} data diperbarui, ${res.sentRecords} dikirim.';
        });
      });
      await service.startHostAndDiscovery();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  void dispose() {
    _peersSub?.cancel();
    _incomingSub?.cancel();
    ref.read(wifiLanSyncServiceProvider).stopAll();
    super.dispose();
  }

  Future<void> _runSync(SyncPeerInfo peer, {bool fullSync = false}) async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(wifiLanSyncServiceProvider)
          .syncWithPeer(peer, fullSync: fullSync);
      final fam = ref.read(activeFamilyProvider).value;
      if (fam != null) {
        await ref
            .read(billNotificationServiceProvider)
            .rescheduleAllForFamily(fam.id);
      }
      if (!mounted) return;
      final modeLabel = fullSync ? 'Sync Penuh' : 'Sync';
      setState(() {
        _lastResultBanner =
            '$modeLabel selesai dengan ${res.peerName}! Kirim ${res.sentRecords} data, terima ${res.receivedApplied} pembaruan.';
      });
      if (res.billConflicts.isNotEmpty) {
        await _promptBillConflictResolution(peer, res.billConflicts);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_lastResultBanner!)),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openManualConnectDialog() async {
    final result = await showDialog<({String host, int port, bool fullSync})>(
      context: context,
      builder: (_) => const _ManualSyncDialog(),
    );
    if (result == null || !mounted) return;

    setState(() {
      _syncing = true;
      _error = null;
    });
    try {
      final service = ref.read(wifiLanSyncServiceProvider);
      final peer = await service.probeManualPeer(
        host: result.host,
        port: result.port,
      );
      final res = await service.syncWithPeer(peer, fullSync: result.fullSync);
      final fam = ref.read(activeFamilyProvider).value;
      if (fam != null) {
        await ref
            .read(billNotificationServiceProvider)
            .rescheduleAllForFamily(fam.id);
      }
      if (!mounted) return;
      final modeLabel = result.fullSync ? 'Sync Penuh manual' : 'Sync manual';
      setState(() {
        _lastResultBanner =
            '$modeLabel berhasil dengan ${res.peerName}! Kirim ${res.sentRecords}, terima ${res.receivedApplied} pembaruan.';
      });
      if (res.billConflicts.isNotEmpty) {
        await _promptBillConflictResolution(peer, res.billConflicts);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _promptBillConflictResolution(
    SyncPeerInfo peer,
    List<BillPaymentConflict> conflicts,
  ) async {
    if (!mounted || conflicts.isEmpty) return;
    final resolutions = await showDialog<List<BillConflictResolution>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BillConflictResolutionDialog(conflicts: conflicts),
    );
    if (resolutions == null || resolutions.isEmpty || !mounted) return;

    setState(() {
      _syncing = true;
      _error = null;
    });
    try {
      await ref
          .read(wifiLanSyncServiceProvider)
          .applyBillConflictResolutions(peer: peer, resolutions: resolutions);
      final fam = ref.read(activeFamilyProvider).value;
      if (fam != null) {
        await ref
            .read(billNotificationServiceProvider)
            .rescheduleAllForFamily(fam.id);
      }
      if (!mounted) return;
      setState(() {
        _lastResultBanner =
            'Konfirmasi ${resolutions.length} konflik pelunasan tagihan berhasil diterapkan & disinkronkan ke kedua HP!';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_lastResultBanner!)),
      );
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final service = ref.watch(wifiLanSyncServiceProvider);
    final historyAsync = ref.watch(syncPeersProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sync Keluarga (Wi-Fi)'),
        actions: [
          IconButton(
            tooltip: 'QR Undang Keluarga',
            icon: const Icon(Icons.qr_code_2_rounded),
            onPressed: () => context.push('/family-qr'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Host Status Card
          Card(
            color: colors.primaryContainer.withValues(alpha: 0.45),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _starting ? Icons.wifi_find_rounded : Icons.wifi_rounded,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _starting
                              ? 'Menyalakan layanan Sync Wi-Fi...'
                              : 'Siap Sync (Terenkripsi AES-256)',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Buka halaman ini di kedua HP pada Wi-Fi rumah atau hotspot yang sama. Data Keluarga (Shared) termasuk transfer masuk/keluar antara Dompet Pribadi ↔ Dompet Keluarga otomatis disinkronkan tanpa membocorkan detail Dompet Pribadi.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (!_starting && service.boundPort != null) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Chip(
                          avatar: const Icon(Icons.lan_outlined, size: 16),
                          label: Text(
                            'IP: ${service.localIpv4 ?? 'Wi-Fi'} : ${service.boundPort}',
                          ),
                        ),
                        if (service.activeFamilyHash != null)
                          Chip(
                            avatar: const Icon(
                              Icons.fingerprint_rounded,
                              size: 16,
                            ),
                            label: Text('ID: ${service.activeFamilyHash}'),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

          if (_lastResultBanner != null) ...[
            const SizedBox(height: 12),
            Card(
              color: AppTheme.incomeColor.withValues(alpha: 0.12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_outline_rounded,
                      color: AppTheme.incomeColor,
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_lastResultBanner!)),
                  ],
                ),
              ),
            ),
          ],

          if (_error != null) ...[
            const SizedBox(height: 12),
            Card(
              color: AppTheme.expenseColor.withValues(alpha: 0.12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      color: AppTheme.expenseColor,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _error!,
                        style: const TextStyle(color: AppTheme.expenseColor),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'HP Keluarga Terdeteksi (${_discovered.length})',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              TextButton.icon(
                onPressed: _syncing ? null : _openManualConnectDialog,
                icon: const Icon(Icons.link_rounded, size: 18),
                label: const Text('IP Manual'),
              ),
            ],
          ),
          const SizedBox(height: 6),

          if (_discovered.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Mencari HP keluarga di Wi-Fi yang sama...',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Pastikan HP pasangan sudah bergabung memakai QR Keluarga Anda dan sedang membuka halaman Sync ini. Jika router memblokir mDNS, gunakan tombol "IP Manual" di atas.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ..._discovered.map(
              (peer) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: colors.primaryContainer,
                              foregroundColor: colors.onPrimaryContainer,
                              child: const Icon(Icons.smartphone_rounded),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    peer.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    '${peer.host}:${peer.port}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 42),
                                ),
                                onPressed:
                                    _syncing ? null : () => _runSync(peer),
                                icon: _syncing
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.sync_rounded, size: 18),
                                label: const Text('Sync Cepat'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 42),
                              ),
                              onPressed: _syncing
                                  ? null
                                  : () => _runSync(peer, fullSync: true),
                              icon: const Icon(
                                Icons.cloud_sync_outlined,
                                size: 18,
                              ),
                              label: const Text('Sync Penuh'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          const SizedBox(height: 18),
          Text(
            'Riwayat Sinkronisasi',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          historyAsync.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text('Error: $e'),
            data: (peers) {
              if (peers.isEmpty) {
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'Belum ada riwayat sync dengan anggota keluarga.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                );
              }
              return Card(
                child: Column(
                  children: peers.map((p) {
                    final dt = DateTime.fromMillisecondsSinceEpoch(
                      p.lastSyncedAt,
                      isUtc: true,
                    ).toLocal();
                    final hh = dt.hour.toString().padLeft(2, '0');
                    final mm = dt.minute.toString().padLeft(2, '0');
                    return ListTile(
                      leading: const Icon(Icons.history_rounded),
                      title: Text(
                        p.peerName,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        'Terakhir sync: ${DateFormatter.formatShortDate(dt)} $hh:$mm${p.lastIp != null ? ' (${p.lastIp})' : ''}',
                      ),
                    );
                  }).toList(),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ManualSyncDialog extends StatefulWidget {
  const _ManualSyncDialog();

  @override
  State<_ManualSyncDialog> createState() => _ManualSyncDialogState();
}

class _ManualSyncDialogState extends State<_ManualSyncDialog> {
  final _ipCtrl = TextEditingController();
  final _portCtrl = TextEditingController();
  bool _fullSync = false;
  String? _validationError;

  @override
  void dispose() {
    _ipCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final host = _ipCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 0;
    if (host.isEmpty || port <= 0 || port > 65535) {
      setState(() {
        _validationError = 'Masukkan Alamat IP dan Port (1–65535) yang valid.';
      });
      return;
    }
    Navigator.pop(context, (host: host, port: port, fullSync: _fullSync));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Sync Manual via IP Wi-Fi'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Lihat Alamat IP & Port pada layar Sync Wi-Fi di HP pasangan (jika pakai Emulator, masukkan IP HP fisik karena Emulator memakai jaringan NAT).',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ipCtrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Alamat IP',
                hintText: 'Contoh: 172.10.23.14',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _portCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Port',
                hintText: 'Contoh: 54321',
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _fullSync,
              onChanged: (v) => setState(() => _fullSync = v ?? false),
              title: const Text(
                'Sync Penuh (kirim ulang semua data keluarga)',
                style: TextStyle(fontSize: 13),
              ),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            if (_validationError != null) ...[
              const SizedBox(height: 8),
              Text(
                _validationError!,
                style: const TextStyle(
                  color: AppTheme.expenseColor,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Sambungkan & Sync'),
        ),
      ],
    );
  }
}

class _BillConflictResolutionDialog extends StatefulWidget {
  const _BillConflictResolutionDialog({required this.conflicts});

  final List<BillPaymentConflict> conflicts;

  @override
  State<_BillConflictResolutionDialog> createState() =>
      _BillConflictResolutionDialogState();
}

class _BillConflictResolutionDialogState
    extends State<_BillConflictResolutionDialog> {
  late final Map<String, BillConflictChoice> _choices;

  @override
  void initState() {
    super.initState();
    _choices = {
      for (final c in widget.conflicts)
        c.conflictKey: c.peerCandidate.updatedAt > c.localCandidate.updatedAt
            ? BillConflictChoice.keepPeer
            : BillConflictChoice.keepLocal,
    };
  }

  String _formatPaidTime(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${DateFormatter.formatShortDate(dt)} $hh:$mm';
  }

  Widget _buildOptionTile({
    required BuildContext context,
    required bool selected,
    required String title,
    required String subtitle,
    required bool isPersonal,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: selected
                ? colors.primaryContainer.withValues(alpha: 0.45)
                : colors.surfaceContainerLow,
            border: Border.all(
              color: selected ? colors.primary : colors.outlineVariant,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 20,
                color: selected ? colors.primary : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (isPersonal)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Icon(
                              Icons.lock_outline_rounded,
                              size: 14,
                              color: AppTheme.warningOf(context),
                            ),
                          ),
                        Expanded(
                          child: Text(
                            title,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final warningColor = AppTheme.warningOf(context);

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: warningColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Konfirmasi Tagihan (${widget.conflicts.length})',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Tagihan berikut dilunasi di kedua HP dengan dompet berbeda sebelum sync. Pilih sumber dompet yang sah — pilihan yang tidak dipilih akan otomatis dibatalkan di kedua HP.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              for (final c in widget.conflicts) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${c.billName} (${c.monthKey})',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _buildOptionTile(
                        context: context,
                        selected:
                            _choices[c.conflictKey] == BillConflictChoice.keepLocal,
                        title:
                            '${c.localCandidate.walletLabel} • ${CurrencyFormatter.formatIdr(c.localCandidate.amount)}',
                        subtitle:
                            'HP ini (${c.localCandidate.memberName}) • ${_formatPaidTime(c.localCandidate.paidAt)}',
                        isPersonal: c.localCandidate.walletScope ==
                            VisibilityScope.personal,
                        onTap: () => setState(
                          () => _choices[c.conflictKey] =
                              BillConflictChoice.keepLocal,
                        ),
                      ),
                      _buildOptionTile(
                        context: context,
                        selected:
                            _choices[c.conflictKey] == BillConflictChoice.keepPeer,
                        title:
                            '${c.peerCandidate.walletLabel} • ${CurrencyFormatter.formatIdr(c.peerCandidate.amount)}',
                        subtitle:
                            'HP pasangan (${c.peerCandidate.memberName}) • ${_formatPaidTime(c.peerCandidate.paidAt)}',
                        isPersonal: c.peerCandidate.walletScope ==
                            VisibilityScope.personal,
                        onTap: () => setState(
                          () => _choices[c.conflictKey] =
                              BillConflictChoice.keepPeer,
                        ),
                      ),
                      _buildOptionTile(
                        context: context,
                        selected:
                            _choices[c.conflictKey] == BillConflictChoice.keepBoth,
                        title: 'Simpan keduanya (bayar patungan / terpisah)',
                        subtitle:
                            'Pertahankan kedua transaksi tanpa membatalkan salah satu.',
                        isPersonal: false,
                        onTap: () => setState(
                          () => _choices[c.conflictKey] =
                              BillConflictChoice.keepBoth,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Nanti Saja'),
        ),
        FilledButton.icon(
          onPressed: () {
            final results = widget.conflicts
                .map(
                  (c) => BillConflictResolution(
                    conflict: c,
                    choice: _choices[c.conflictKey] ??
                        BillConflictChoice.keepLocal,
                  ),
                )
                .toList();
            Navigator.pop(context, results);
          },
          icon: const Icon(Icons.check_rounded, size: 18),
          label: const Text('Terapkan & Sinkronkan'),
        ),
      ],
    );
  }
}
