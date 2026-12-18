import 'package:drift/drift.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';

class SyncMergeStats {
  const SyncMergeStats({
    required this.applied,
    required this.skipped,
  });

  final int applied;
  final int skipped;
}

class SyncPayloadSummary {
  const SyncPayloadSummary({
    required this.payload,
    required this.recordCount,
  });

  final Map<String, dynamic> payload;
  final int recordCount;
}

/// Offline-first Delta Export & Conflict-Free Last-Write-Wins (LWW) Merge Engine.
/// Strictly exports ONLY `visibility = shared` wallets, budgets, bills, and shared
/// transactions — plus privacy-preserving projections of cross-visibility transfers
/// (`Personal -> Shared` as shared inflow, `Shared -> Personal` as shared outflow)
/// so family shared wallet balances stay 100% accurate across devices without ever
/// exposing any personal wallet or personal-only transaction.
class SyncEngine {
  SyncEngine(this.db);

  final AppDatabase db;

  /// Exports all shared records for [familyId] with `updatedAt > sinceTimestamp`,
  /// plus projected cross-visibility transfers that move money into or out of
  /// shared wallets.
  Future<SyncPayloadSummary> exportSharedDelta({
    required String familyId,
    required int sinceTimestamp,
  }) async {
    final family = await (db.select(db.families)
          ..where((f) => f.id.equals(familyId))
          ..limit(1))
        .getSingleOrNull();

    final allMembers = await (db.select(db.members)
          ..where((m) => m.familyId.equals(familyId)))
        .get();
    final allCategories = await (db.select(db.categories)
          ..where((c) => c.familyId.equals(familyId)))
        .get();
    final allWallets = await (db.select(db.wallets)
          ..where((w) => w.familyId.equals(familyId)))
        .get();

    final memberById = {for (final m in allMembers) m.id: m};
    final categoryById = {for (final c in allCategories) c.id: c};
    final walletById = {for (final w in allWallets) w.id: w};

    final exportMembers = <String, Member>{
      for (final m in allMembers)
        if (m.updatedAt > sinceTimestamp) m.id: m,
    };
    final exportCategories = <String, Category>{
      for (final c in allCategories)
        if (c.updatedAt > sinceTimestamp) c.id: c,
    };
    final exportWallets = <String, Wallet>{
      for (final w in allWallets)
        if (w.visibility == VisibilityScope.shared &&
            w.updatedAt > sinceTimestamp)
          w.id: w,
    };

    final budgets = await (db.select(db.budgets)
          ..where(
            (b) =>
                b.familyId.equals(familyId) &
                b.visibility.equals(VisibilityScope.shared) &
                b.updatedAt.isBiggerThanValue(sinceTimestamp),
          ))
        .get();

    final bills = await (db.select(db.recurringBills)
          ..where(
            (b) =>
                b.familyId.equals(familyId) &
                b.visibility.equals(VisibilityScope.shared) &
                b.updatedAt.isBiggerThanValue(sinceTimestamp),
          ))
        .get();

    final sharedTransactions = await (db.select(db.transactions)
          ..where(
            (t) =>
                t.familyId.equals(familyId) &
                t.visibility.equals(VisibilityScope.shared) &
                t.updatedAt.isBiggerThanValue(sinceTimestamp),
          ))
        .get();

    // Always inspect personal-marked transfers for cross-visibility projections
    // (Personal <-> Shared). Including them regardless of sinceTimestamp ensures
    // peers that previously synced on older app versions automatically self-heal
    // missing shared inflows/outflows on their very next normal Sync (100% idempotent
    // under LWW merge). Pure Personal -> Personal transfers are strictly skipped.
    final personalTransfers = await (db.select(db.transactions)
          ..where(
            (t) =>
                t.familyId.equals(familyId) &
                t.type.equals(TransactionType.transfer) &
                t.visibility.equals(VisibilityScope.personal),
          ))
        .get();

    final exportedTransactions = <Map<String, dynamic>>[];
    final exportedTxIds = <String>{};

    for (final t in sharedTransactions) {
      final srcWallet = walletById[t.walletId];
      final dstWallet =
          t.toWalletId != null ? walletById[t.toWalletId!] : null;
      // Never leak a transaction referencing a personal wallet.
      if (srcWallet?.visibility == VisibilityScope.personal) continue;
      if (dstWallet?.visibility == VisibilityScope.personal) continue;

      exportedTransactions.add(_encodeTransaction(t));
      exportedTxIds.add(t.id);
    }

    for (final t in personalTransfers) {
      if (exportedTxIds.contains(t.id)) continue;
      final srcWallet = walletById[t.walletId];
      final dstWallet =
          t.toWalletId != null ? walletById[t.toWalletId!] : null;
      if (srcWallet == null || dstWallet == null) continue;

      final srcIsPersonal = srcWallet.visibility == VisibilityScope.personal;
      final dstIsPersonal = dstWallet.visibility == VisibilityScope.personal;
      if (srcIsPersonal == dstIsPersonal) {
        // Pure Personal -> Personal (must stay 100% private) or malformed Shared -> Shared.
        continue;
      }

      final memberName = memberById[t.memberId]?.name ?? 'Anggota';

      if (srcIsPersonal && !dstIsPersonal) {
        // Personal -> Shared: project as a shared income into the shared target wallet
        // without leaking the sender's personal wallet ID or name.
        final defaultIncCat = '${familyId}_inc_other';
        final catId = categoryById.containsKey(defaultIncCat)
            ? defaultIncCat
            : allCategories
                .where((c) => c.type == CategoryType.income && !c.isDeleted)
                .firstOrNull
                ?.id;
        exportedTransactions.add({
          'id': t.id,
          'family_id': t.familyId,
          'member_id': t.memberId,
          'wallet_id': dstWallet.id,
          'to_wallet_id': null,
          'category_id': catId,
          'type': TransactionType.income,
          'amount': t.amount,
          'date': t.date,
          'merchant': _cleanCrossMerchant(
            original: t.merchant,
            personalWalletName: srcWallet.name,
            fallback: 'Transfer Masuk dari $memberName',
          ),
          'note': _buildCrossNote(
            originalNote: t.note,
            personalWalletName: srcWallet.name,
            suffix: 'Transfer masuk dari dompet pribadi $memberName',
          ),
          'receipt_hash': t.receiptHash,
          'source': TransactionSource.syncCrossIn,
          'visibility': VisibilityScope.shared,
          'created_at': t.createdAt,
          'updated_at': t.updatedAt,
          'updated_by_device_id': t.updatedByDeviceId,
          'is_deleted': t.isDeleted,
        });
        exportedTxIds.add(t.id);
      } else if (!srcIsPersonal && dstIsPersonal) {
        // Shared -> Personal: project as a shared expense out of the shared source wallet
        // without leaking the owner's personal wallet ID or name.
        final defaultExpCat = '${familyId}_exp_other';
        final catId = categoryById.containsKey(defaultExpCat)
            ? defaultExpCat
            : allCategories
                .where((c) => c.type == CategoryType.expense && !c.isDeleted)
                .firstOrNull
                ?.id;
        exportedTransactions.add({
          'id': t.id,
          'family_id': t.familyId,
          'member_id': t.memberId,
          'wallet_id': srcWallet.id,
          'to_wallet_id': null,
          'category_id': catId,
          'type': TransactionType.expense,
          'amount': t.amount,
          'date': t.date,
          'merchant': _cleanCrossMerchant(
            original: t.merchant,
            personalWalletName: dstWallet.name,
            fallback: 'Transfer Keluar ke $memberName',
          ),
          'note': _buildCrossNote(
            originalNote: t.note,
            personalWalletName: dstWallet.name,
            suffix: 'Transfer keluar ke dompet pribadi $memberName',
          ),
          'receipt_hash': t.receiptHash,
          'source': TransactionSource.syncCrossOut,
          'visibility': VisibilityScope.shared,
          'created_at': t.createdAt,
          'updated_at': t.updatedAt,
          'updated_by_device_id': t.updatedByDeviceId,
          'is_deleted': t.isDeleted,
        });
        exportedTxIds.add(t.id);
      }
    }

    // Ensure referential completeness for any member/shared-wallet/category referenced
    // by exported transactions, budgets, or bills (prevents FK gaps on delta sync).
    void ensureMember(String? id) {
      if (id == null || exportMembers.containsKey(id)) return;
      final m = memberById[id];
      if (m != null) exportMembers[id] = m;
    }

    void ensureSharedWallet(String? id) {
      if (id == null || exportWallets.containsKey(id)) return;
      final w = walletById[id];
      if (w != null && w.visibility == VisibilityScope.shared) {
        exportWallets[id] = w;
      }
    }

    void ensureCategory(String? id) {
      if (id == null || exportCategories.containsKey(id)) return;
      final c = categoryById[id];
      if (c != null) exportCategories[id] = c;
    }

    for (final txMap in exportedTransactions) {
      ensureMember(txMap['member_id'] as String?);
      ensureSharedWallet(txMap['wallet_id'] as String?);
      ensureSharedWallet(txMap['to_wallet_id'] as String?);
      ensureCategory(txMap['category_id'] as String?);
    }
    for (final b in budgets) {
      ensureCategory(b.categoryId);
    }
    for (final bill in bills) {
      ensureCategory(bill.categoryId);
      ensureSharedWallet(bill.walletId);
    }

    final members = exportMembers.values.toList();
    final categories = exportCategories.values.toList();
    final wallets = exportWallets.values.toList();

    final includeFamily = family != null && family.updatedAt > sinceTimestamp;
    final totalCount = (includeFamily ? 1 : 0) +
        members.length +
        categories.length +
        wallets.length +
        budgets.length +
        bills.length +
        exportedTransactions.length;

    final payload = <String, dynamic>{
      'v': SyncConstants.protocolVersion,
      'family_id': familyId,
      'exported_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'family': includeFamily ? _encodeFamily(family) : null,
      'members': members.map(_encodeMember).toList(),
      'categories': categories.map(_encodeCategory).toList(),
      'wallets': wallets.map(_encodeWallet).toList(),
      'budgets': budgets.map(_encodeBudget).toList(),
      'recurring_bills': bills.map(_encodeBill).toList(),
      'transactions': exportedTransactions,
    };

    return SyncPayloadSummary(payload: payload, recordCount: totalCount);
  }

  /// Atomically merges an incoming decrypted delta payload into local SQLite using
  /// Last-Write-Wins (`updatedAt` + deterministic `updatedByDeviceId` tie-breaker)
  /// and set-union merging for `recurring_bills.paidMonths`.
  Future<SyncMergeStats> mergeSharedDelta({
    required String expectedFamilyId,
    required Map<String, dynamic> payload,
  }) async {
    if (payload['family_id'] != expectedFamilyId) {
      throw ArgumentError('family_id pada payload tidak cocok.');
    }

    var applied = 0;
    var skipped = 0;

    await db.transaction(() async {
      // 1. Family metadata
      final rawFamily = payload['family'];
      if (rawFamily is Map<String, dynamic>) {
        final local = await (db.select(db.families)
              ..where((f) => f.id.equals(rawFamily['id'] as String))
              ..limit(1))
            .getSingleOrNull();
        if (local == null ||
            _incomingWins(
              incomingTs: rawFamily['updated_at'] as int,
              incomingDevice: rawFamily['updated_by_device_id'] as String,
              localTs: local.updatedAt,
              localDevice: local.updatedByDeviceId,
            )) {
          await db.into(db.families).insertOnConflictUpdate(
                FamiliesCompanion.insert(
                  id: rawFamily['id'] as String,
                  name: rawFamily['name'] as String,
                  paydayDay: Value(rawFamily['payday_day'] as int),
                  currency: Value(rawFamily['currency'] as String? ?? 'IDR'),
                  createdAt: rawFamily['created_at'] as int,
                  updatedAt: rawFamily['updated_at'] as int,
                  updatedByDeviceId: rawFamily['updated_by_device_id'] as String,
                  isDeleted: Value(rawFamily['is_deleted'] as bool? ?? false),
                ),
              );
          applied++;
        } else {
          skipped++;
        }
      }

      // 2. Members
      for (final raw in _listOfMaps(payload['members'])) {
        final id = raw['id'] as String;
        final local = await (db.select(db.members)
              ..where((m) => m.id.equals(id))
              ..limit(1))
            .getSingleOrNull();
        if (local == null ||
            _incomingWins(
              incomingTs: raw['updated_at'] as int,
              incomingDevice: raw['updated_by_device_id'] as String,
              localTs: local.updatedAt,
              localDevice: local.updatedByDeviceId,
            )) {
          await db.into(db.members).insertOnConflictUpdate(
                MembersCompanion.insert(
                  id: id,
                  familyId: raw['family_id'] as String,
                  deviceId: raw['device_id'] as String,
                  name: raw['name'] as String,
                  role: Value(raw['role'] as String? ?? MemberRole.member),
                  avatarColor: Value(raw['avatar_color'] as int? ?? 0xFF0E7C66),
                  createdAt: raw['created_at'] as int,
                  updatedAt: raw['updated_at'] as int,
                  updatedByDeviceId: raw['updated_by_device_id'] as String,
                  isDeleted: Value(raw['is_deleted'] as bool? ?? false),
                ),
              );
          applied++;
        } else {
          skipped++;
        }
      }

      // 3. Categories
      for (final raw in _listOfMaps(payload['categories'])) {
        final id = raw['id'] as String;
        final local = await (db.select(db.categories)
              ..where((c) => c.id.equals(id))
              ..limit(1))
            .getSingleOrNull();
        if (local == null ||
            _incomingWins(
              incomingTs: raw['updated_at'] as int,
              incomingDevice: raw['updated_by_device_id'] as String,
              localTs: local.updatedAt,
              localDevice: local.updatedByDeviceId,
            )) {
          await db.into(db.categories).insertOnConflictUpdate(
                CategoriesCompanion.insert(
                  id: id,
                  familyId: raw['family_id'] as String,
                  name: raw['name'] as String,
                  type: raw['type'] as String,
                  icon: raw['icon'] as String,
                  color: raw['color'] as int,
                  isDefault: Value(raw['is_default'] as bool? ?? false),
                  createdAt: raw['created_at'] as int,
                  updatedAt: raw['updated_at'] as int,
                  updatedByDeviceId: raw['updated_by_device_id'] as String,
                  isDeleted: Value(raw['is_deleted'] as bool? ?? false),
                ),
              );
          applied++;
        } else {
          skipped++;
        }
      }

      // 4. Shared Wallets only
      for (final raw in _listOfMaps(payload['wallets'])) {
        if (raw['visibility'] != VisibilityScope.shared) continue;
        final id = raw['id'] as String;
        final local = await (db.select(db.wallets)
              ..where((w) => w.id.equals(id))
              ..limit(1))
            .getSingleOrNull();
        if (local == null ||
            _incomingWins(
              incomingTs: raw['updated_at'] as int,
              incomingDevice: raw['updated_by_device_id'] as String,
              localTs: local.updatedAt,
              localDevice: local.updatedByDeviceId,
            )) {
          await db.into(db.wallets).insertOnConflictUpdate(
                WalletsCompanion.insert(
                  id: id,
                  familyId: raw['family_id'] as String,
                  ownerMemberId: Value(raw['owner_member_id'] as String?),
                  name: raw['name'] as String,
                  type: raw['type'] as String,
                  visibility: const Value(VisibilityScope.shared),
                  initialBalance: Value(raw['initial_balance'] as int? ?? 0),
                  icon: Value(
                    raw['icon'] as String? ?? 'account_balance_wallet',
                  ),
                  color: Value(raw['color'] as int? ?? 0xFF0E7C66),
                  createdAt: raw['created_at'] as int,
                  updatedAt: raw['updated_at'] as int,
                  updatedByDeviceId: raw['updated_by_device_id'] as String,
                  isDeleted: Value(raw['is_deleted'] as bool? ?? false),
                ),
              );
          applied++;
        } else {
          skipped++;
        }
      }

      // 5. Shared Budgets
      for (final raw in _listOfMaps(payload['budgets'])) {
        if (raw['visibility'] != VisibilityScope.shared) continue;
        final id = raw['id'] as String;
        final local = await (db.select(db.budgets)
              ..where((b) => b.id.equals(id))
              ..limit(1))
            .getSingleOrNull();
        if (local == null ||
            _incomingWins(
              incomingTs: raw['updated_at'] as int,
              incomingDevice: raw['updated_by_device_id'] as String,
              localTs: local.updatedAt,
              localDevice: local.updatedByDeviceId,
            )) {
          await db.into(db.budgets).insertOnConflictUpdate(
                BudgetsCompanion.insert(
                  id: id,
                  familyId: raw['family_id'] as String,
                  categoryId: raw['category_id'] as String,
                  monthKey: raw['month_key'] as String,
                  limitAmount: raw['limit_amount'] as int,
                  visibility: const Value(VisibilityScope.shared),
                  createdAt: raw['created_at'] as int,
                  updatedAt: raw['updated_at'] as int,
                  updatedByDeviceId: raw['updated_by_device_id'] as String,
                  isDeleted: Value(raw['is_deleted'] as bool? ?? false),
                ),
              );
          applied++;
        } else {
          skipped++;
        }
      }

      // 6. Shared Recurring Bills (with union merge on paidMonths!)
      for (final raw in _listOfMaps(payload['recurring_bills'])) {
        if (raw['visibility'] != VisibilityScope.shared) continue;
        final id = raw['id'] as String;
        final local = await (db.select(db.recurringBills)
              ..where((b) => b.id.equals(id))
              ..limit(1))
            .getSingleOrNull();

        final incomingPaid = _parsePaidString(
          raw['paid_months'] as String? ?? '',
          raw['last_paid_month'] as String?,
        );
        final localPaid =
            local != null ? AppDatabase.parsePaidMonths(local) : <String>{};
        final unionPaid = {...localPaid, ...incomingPaid}.toList()..sort();
        final mergedPaidStr = unionPaid.join(',');
        final mergedLastPaid = unionPaid.isNotEmpty ? unionPaid.last : null;

        final wins = local == null ||
            _incomingWins(
              incomingTs: raw['updated_at'] as int,
              incomingDevice: raw['updated_by_device_id'] as String,
              localTs: local.updatedAt,
              localDevice: local.updatedByDeviceId,
            );

        if (wins) {
          await db.into(db.recurringBills).insertOnConflictUpdate(
                RecurringBillsCompanion.insert(
                  id: id,
                  familyId: raw['family_id'] as String,
                  walletId: Value(raw['wallet_id'] as String?),
                  categoryId: raw['category_id'] as String,
                  name: raw['name'] as String,
                  amount: raw['amount'] as int,
                  dueDay: raw['due_day'] as int,
                  startMonth: Value(raw['start_month'] as String?),
                  endMonth: Value(raw['end_month'] as String?),
                  lastPaidMonth: Value(mergedLastPaid),
                  paidMonths: Value(mergedPaidStr),
                  isActive: Value(raw['is_active'] as bool? ?? true),
                  visibility: const Value(VisibilityScope.shared),
                  createdAt: raw['created_at'] as int,
                  updatedAt: raw['updated_at'] as int,
                  updatedByDeviceId: raw['updated_by_device_id'] as String,
                  isDeleted: Value(raw['is_deleted'] as bool? ?? false),
                ),
              );
          applied++;
        } else if (mergedPaidStr != local.paidMonths) {
          // Even if local metadata is newer, never lose paid months reported by peer
          await (db.update(db.recurringBills)..where((b) => b.id.equals(id)))
              .write(
            RecurringBillsCompanion(
              paidMonths: Value(mergedPaidStr),
              lastPaidMonth: Value(mergedLastPaid),
            ),
          );
          applied++;
        } else {
          skipped++;
        }
      }

      // 7. Shared Transactions (including projected cross-visibility entries)
      final knownMemberIds = (await (db.select(db.members)
                ..where((m) => m.familyId.equals(expectedFamilyId)))
              .get())
          .map((m) => m.id)
          .toSet();
      final knownWalletIds = (await (db.select(db.wallets)
                ..where((w) => w.familyId.equals(expectedFamilyId)))
              .get())
          .map((w) => w.id)
          .toSet();
      final knownCategoryIds = (await (db.select(db.categories)
                ..where((c) => c.familyId.equals(expectedFamilyId)))
              .get())
          .map((c) => c.id)
          .toSet();

      for (final raw in _listOfMaps(payload['transactions'])) {
        if (raw['visibility'] != VisibilityScope.shared) continue;
        final id = raw['id'] as String;
        final walletId = raw['wallet_id'] as String;
        final toWalletId = raw['to_wallet_id'] as String?;
        final memberId = raw['member_id'] as String;

        // Protect SQLite FK integrity: skip any transaction whose referenced
        // member or wallet is unknown locally.
        if (!knownWalletIds.contains(walletId) ||
            (toWalletId != null && !knownWalletIds.contains(toWalletId)) ||
            !knownMemberIds.contains(memberId)) {
          skipped++;
          continue;
        }

        final local = await (db.select(db.transactions)
              ..where((t) => t.id.equals(id))
              ..limit(1))
            .getSingleOrNull();

        // Owner protection: never let a peer's reflected cross-visibility projection
        // overwrite the originating owner's 2-wallet personal<->shared transfer.
        if (local != null &&
            local.type == TransactionType.transfer &&
            local.visibility == VisibilityScope.personal) {
          skipped++;
          continue;
        }

        final rawCatId = raw['category_id'] as String?;
        String? resolvedCatId = rawCatId;
        if (resolvedCatId != null && !knownCategoryIds.contains(resolvedCatId)) {
          final fallbackId = raw['type'] == TransactionType.income
              ? '${expectedFamilyId}_inc_other'
              : '${expectedFamilyId}_exp_other';
          resolvedCatId =
              knownCategoryIds.contains(fallbackId) ? fallbackId : null;
        }

        if (local == null ||
            _incomingWins(
              incomingTs: raw['updated_at'] as int,
              incomingDevice: raw['updated_by_device_id'] as String,
              localTs: local.updatedAt,
              localDevice: local.updatedByDeviceId,
            )) {
          await db.into(db.transactions).insertOnConflictUpdate(
                TransactionsCompanion.insert(
                  id: id,
                  familyId: raw['family_id'] as String,
                  memberId: memberId,
                  walletId: walletId,
                  toWalletId: Value(toWalletId),
                  categoryId: Value(resolvedCatId),
                  type: raw['type'] as String,
                  amount: raw['amount'] as int,
                  date: raw['date'] as int,
                  merchant: Value(raw['merchant'] as String?),
                  note: Value(raw['note'] as String?),
                  receiptHash: Value(raw['receipt_hash'] as String?),
                  source: Value(
                    raw['source'] as String? ?? TransactionSource.manual,
                  ),
                  visibility: const Value(VisibilityScope.shared),
                  createdAt: raw['created_at'] as int,
                  updatedAt: raw['updated_at'] as int,
                  updatedByDeviceId: raw['updated_by_device_id'] as String,
                  isDeleted: Value(raw['is_deleted'] as bool? ?? false),
                ),
              );
          applied++;
        } else {
          skipped++;
        }
      }
    });

    return SyncMergeStats(applied: applied, skipped: skipped);
  }

  bool _incomingWins({
    required int incomingTs,
    required String incomingDevice,
    required int localTs,
    required String localDevice,
  }) {
    if (incomingTs > localTs) return true;
    if (incomingTs < localTs) return false;
    return incomingDevice.compareTo(localDevice) > 0;
  }

  Set<String> _parsePaidString(String paidMonths, String? lastPaid) {
    final set = <String>{};
    if (paidMonths.isNotEmpty) {
      for (final p in paidMonths.split(',')) {
        final t = p.trim();
        if (t.isNotEmpty) set.add(t);
      }
    }
    if (lastPaid != null && lastPaid.isNotEmpty) set.add(lastPaid);
    return set;
  }

  List<Map<String, dynamic>> _listOfMaps(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  String _cleanCrossMerchant({
    required String? original,
    required String personalWalletName,
    required String fallback,
  }) {
    final trimmed = original?.trim() ?? '';
    if (trimmed.isEmpty) return fallback;
    if (_mentionsPersonalWallet(trimmed, personalWalletName)) {
      return fallback;
    }
    return trimmed;
  }

  String _buildCrossNote({
    required String? originalNote,
    required String personalWalletName,
    required String suffix,
  }) {
    final trimmed = originalNote?.trim() ?? '';
    if (trimmed.isEmpty ||
        _mentionsPersonalWallet(trimmed, personalWalletName)) {
      return suffix;
    }
    if (trimmed.toLowerCase().contains(suffix.toLowerCase())) {
      return trimmed;
    }
    return '$trimmed • $suffix';
  }

  bool _mentionsPersonalWallet(String text, String personalWalletName) {
    final needle = personalWalletName.trim().toLowerCase();
    if (needle.length < 3) return false;
    return text.toLowerCase().contains(needle);
  }

  Map<String, dynamic> _encodeFamily(Family f) => {
        'id': f.id,
        'name': f.name,
        'payday_day': f.paydayDay,
        'currency': f.currency,
        'created_at': f.createdAt,
        'updated_at': f.updatedAt,
        'updated_by_device_id': f.updatedByDeviceId,
        'is_deleted': f.isDeleted,
      };

  Map<String, dynamic> _encodeMember(Member m) => {
        'id': m.id,
        'family_id': m.familyId,
        'device_id': m.deviceId,
        'name': m.name,
        'role': m.role,
        'avatar_color': m.avatarColor,
        'created_at': m.createdAt,
        'updated_at': m.updatedAt,
        'updated_by_device_id': m.updatedByDeviceId,
        'is_deleted': m.isDeleted,
      };

  Map<String, dynamic> _encodeCategory(Category c) => {
        'id': c.id,
        'family_id': c.familyId,
        'name': c.name,
        'type': c.type,
        'icon': c.icon,
        'color': c.color,
        'is_default': c.isDefault,
        'created_at': c.createdAt,
        'updated_at': c.updatedAt,
        'updated_by_device_id': c.updatedByDeviceId,
        'is_deleted': c.isDeleted,
      };

  Map<String, dynamic> _encodeWallet(Wallet w) => {
        'id': w.id,
        'family_id': w.familyId,
        'owner_member_id': w.ownerMemberId,
        'name': w.name,
        'type': w.type,
        'visibility': w.visibility,
        'initial_balance': w.initialBalance,
        'icon': w.icon,
        'color': w.color,
        'created_at': w.createdAt,
        'updated_at': w.updatedAt,
        'updated_by_device_id': w.updatedByDeviceId,
        'is_deleted': w.isDeleted,
      };

  Map<String, dynamic> _encodeBudget(Budget b) => {
        'id': b.id,
        'family_id': b.familyId,
        'category_id': b.categoryId,
        'month_key': b.monthKey,
        'limit_amount': b.limitAmount,
        'visibility': b.visibility,
        'created_at': b.createdAt,
        'updated_at': b.updatedAt,
        'updated_by_device_id': b.updatedByDeviceId,
        'is_deleted': b.isDeleted,
      };

  Map<String, dynamic> _encodeBill(RecurringBill b) => {
        'id': b.id,
        'family_id': b.familyId,
        'wallet_id': b.walletId,
        'category_id': b.categoryId,
        'name': b.name,
        'amount': b.amount,
        'due_day': b.dueDay,
        'start_month': b.startMonth,
        'end_month': b.endMonth,
        'last_paid_month': b.lastPaidMonth,
        'paid_months': b.paidMonths,
        'is_active': b.isActive,
        'visibility': b.visibility,
        'created_at': b.createdAt,
        'updated_at': b.updatedAt,
        'updated_by_device_id': b.updatedByDeviceId,
        'is_deleted': b.isDeleted,
      };

  Map<String, dynamic> _encodeTransaction(Transaction t) => {
        'id': t.id,
        'family_id': t.familyId,
        'member_id': t.memberId,
        'wallet_id': t.walletId,
        'to_wallet_id': t.toWalletId,
        'category_id': t.categoryId,
        'type': t.type,
        'amount': t.amount,
        'date': t.date,
        'merchant': t.merchant,
        'note': t.note,
        'receipt_hash': t.receiptHash,
        'source': t.source,
        'visibility': t.visibility,
        'created_at': t.createdAt,
        'updated_at': t.updatedAt,
        'updated_by_device_id': t.updatedByDeviceId,
        'is_deleted': t.isDeleted,
      };
}
