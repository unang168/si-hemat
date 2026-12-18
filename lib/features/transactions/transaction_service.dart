import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/security/secure_storage_service.dart';
import 'package:si_hemat/features/onboarding/onboarding_service.dart';
import 'package:uuid/uuid.dart';

class TransactionService {
  TransactionService({
    required this.db,
    required this.keyStore,
    required this.onboarding,
  });

  final AppDatabase db;
  final SecureKeyStore keyStore;
  final OnboardingService onboarding;
  static const Uuid _uuid = Uuid();

  Future<String> _resolveMemberId(String familyId) async {
    final stored = await keyStore.read(SecureStorageKeys.memberId);
    if (stored != null && stored.isNotEmpty) return stored;
    final members = await db.getFamilyMembers(familyId);
    if (members.isEmpty) {
      throw StateError('Belum ada anggota keluarga terdaftar.');
    }
    return members.first.id;
  }

  /// Determines sync visibility safely:
  /// If any involved wallet is personal, the transaction stays personal so
  /// personal wallet foreign keys never leak into shared Wi-Fi sync.
  String resolveVisibility({
    required Wallet sourceWallet,
    Wallet? targetWallet,
  }) {
    if (sourceWallet.visibility == VisibilityScope.personal) {
      return VisibilityScope.personal;
    }
    if (targetWallet != null &&
        targetWallet.visibility == VisibilityScope.personal) {
      return VisibilityScope.personal;
    }
    return VisibilityScope.shared;
  }

  Future<String> createTransaction({
    required String familyId,
    required Wallet sourceWallet,
    Wallet? targetWallet,
    String? categoryId,
    required String type,
    required int amount,
    required DateTime date,
    String? merchant,
    String? note,
    String? receiptHash,
    String source = TransactionSource.manual,
  }) async {
    if (amount <= 0) {
      throw ArgumentError('Nominal harus lebih dari Rp 0.');
    }
    if (type == TransactionType.transfer) {
      if (targetWallet == null) {
        throw ArgumentError('Dompet tujuan transfer wajib dipilih.');
      }
      if (targetWallet.id == sourceWallet.id) {
        throw ArgumentError('Dompet asal dan tujuan tidak boleh sama.');
      }
    } else if (categoryId == null || categoryId.isEmpty) {
      throw ArgumentError('Kategori wajib dipilih.');
    }

    final deviceId = await onboarding.getOrCreateDeviceId();
    final memberId = await _resolveMemberId(familyId);
    final visibility = resolveVisibility(
      sourceWallet: sourceWallet,
      targetWallet: targetWallet,
    );

    return db.insertTransaction(
      id: _uuid.v4(),
      familyId: familyId,
      memberId: memberId,
      walletId: sourceWallet.id,
      toWalletId: type == TransactionType.transfer ? targetWallet?.id : null,
      categoryId: type == TransactionType.transfer ? null : categoryId,
      type: type,
      amount: amount,
      date: date,
      merchant: merchant,
      note: note,
      receiptHash: receiptHash,
      source: source,
      visibility: visibility,
      deviceId: deviceId,
    );
  }

  Future<void> updateTransaction({
    required String transactionId,
    required Wallet sourceWallet,
    Wallet? targetWallet,
    String? categoryId,
    required String type,
    required int amount,
    required DateTime date,
    String? merchant,
    String? note,
  }) async {
    if (amount <= 0) {
      throw ArgumentError('Nominal harus lebih dari Rp 0.');
    }
    if (type == TransactionType.transfer) {
      if (targetWallet == null) {
        throw ArgumentError('Dompet tujuan transfer wajib dipilih.');
      }
      if (targetWallet.id == sourceWallet.id) {
        throw ArgumentError('Dompet asal dan tujuan tidak boleh sama.');
      }
    } else if (categoryId == null || categoryId.isEmpty) {
      throw ArgumentError('Kategori wajib dipilih.');
    }

    final deviceId = await onboarding.getOrCreateDeviceId();
    final visibility = resolveVisibility(
      sourceWallet: sourceWallet,
      targetWallet: targetWallet,
    );

    await db.updateTransactionRow(
      id: transactionId,
      walletId: sourceWallet.id,
      toWalletId: type == TransactionType.transfer ? targetWallet?.id : null,
      categoryId: type == TransactionType.transfer ? null : categoryId,
      type: type,
      amount: amount,
      date: date,
      merchant: merchant,
      note: note,
      visibility: visibility,
      deviceId: deviceId,
    );
  }

  static const int defaultArchiveRetentionDays = 7;
  static const int minArchiveRetentionDays = 1;
  static const int maxArchiveRetentionDays = 365;

  static DateTime deletedAtOf(Transaction tx) =>
      DateTime.fromMillisecondsSinceEpoch(tx.updatedAt, isUtc: true).toLocal();

  static DateTime expiresAtOf(Transaction tx, int retentionDays) {
    final safeDays =
        retentionDays.clamp(minArchiveRetentionDays, maxArchiveRetentionDays);
    return deletedAtOf(tx).add(Duration(days: safeDays));
  }

  static bool isArchiveExpired(
    Transaction tx, {
    required int retentionDays,
    DateTime? now,
  }) {
    final refNow = now ?? DateTime.now();
    return refNow.isAfter(expiresAtOf(tx, retentionDays));
  }

  static Duration remainingArchiveDuration(
    Transaction tx, {
    required int retentionDays,
    DateTime? now,
  }) {
    final refNow = now ?? DateTime.now();
    return expiresAtOf(tx, retentionDays).difference(refNow);
  }

  static String formatArchiveRemaining(
    Transaction tx, {
    required int retentionDays,
    DateTime? now,
  }) {
    final safeDays =
        retentionDays.clamp(minArchiveRetentionDays, maxArchiveRetentionDays);
    final remaining = remainingArchiveDuration(
      tx,
      retentionDays: safeDays,
      now: now,
    );
    if (remaining.isNegative) {
      return 'Kedaluwarsa (>$safeDays hari)';
    }
    if (remaining.inDays >= 1) {
      final remHours = remaining.inHours % 24;
      return remHours > 0
          ? 'Sisa ${remaining.inDays} hari $remHours jam'
          : 'Sisa ${remaining.inDays} hari';
    }
    if (remaining.inHours >= 1) {
      final remMins = remaining.inMinutes % 60;
      return remMins > 0
          ? 'Sisa ${remaining.inHours} jam $remMins mnt'
          : 'Sisa ${remaining.inHours} jam';
    }
    final mins = remaining.inMinutes.clamp(1, 59);
    return 'Sisa $mins menit';
  }

  Future<int> loadArchiveRetentionDays() async {
    final raw = await keyStore.read(SecureStorageKeys.archiveRetentionDays);
    final parsed = int.tryParse(raw ?? '');
    if (parsed == null) return defaultArchiveRetentionDays;
    return parsed.clamp(minArchiveRetentionDays, maxArchiveRetentionDays);
  }

  Future<int> setArchiveRetentionDays(int days) async {
    final clamped =
        days.clamp(minArchiveRetentionDays, maxArchiveRetentionDays);
    await keyStore.write(
      SecureStorageKeys.archiveRetentionDays,
      clamped.toString(),
    );
    return clamped;
  }

  Future<void> deleteTransaction(
    String transactionId, {
    DateTime? deletedAt,
  }) async {
    final deviceId = await onboarding.getOrCreateDeviceId();
    await db.softDeleteTransaction(
      id: transactionId,
      deviceId: deviceId,
      deletedAt: deletedAt,
    );
  }

  Future<int> deleteTransactionsBulk(
    List<String> transactionIds, {
    DateTime? deletedAt,
  }) async {
    if (transactionIds.isEmpty) return 0;
    final deviceId = await onboarding.getOrCreateDeviceId();
    return db.bulkSoftDeleteTransactions(
      ids: transactionIds,
      deviceId: deviceId,
      deletedAt: deletedAt,
    );
  }

  Future<void> restoreTransaction(
    String transactionId, {
    DateTime? now,
    bool enforceRetention = true,
  }) async {
    if (enforceRetention) {
      final existing = await db.getTransactionById(transactionId);
      if (existing != null && existing.isDeleted) {
        final retentionDays = await loadArchiveRetentionDays();
        if (isArchiveExpired(
          existing,
          retentionDays: retentionDays,
          now: now,
        )) {
          throw StateError(
            'Transaksi sudah melewati batas waktu arsip ($retentionDays hari) dan tidak dapat diaktifkan kembali.',
          );
        }
      }
    }
    final deviceId = await onboarding.getOrCreateDeviceId();
    await db.restoreTransaction(id: transactionId, deviceId: deviceId);
  }

  Future<({int restoredCount, int expiredSkippedCount})>
      restoreTransactionsBulk(
    List<String> transactionIds, {
    DateTime? now,
  }) async {
    if (transactionIds.isEmpty) {
      return (restoredCount: 0, expiredSkippedCount: 0);
    }
    final retentionDays = await loadArchiveRetentionDays();
    final rows = await db.getTransactionsByIds(transactionIds);
    final eligibleIds = <String>[];
    var expiredSkipped = 0;

    for (final row in rows) {
      if (!row.isDeleted) continue;
      if (isArchiveExpired(row, retentionDays: retentionDays, now: now)) {
        expiredSkipped++;
      } else {
        eligibleIds.add(row.id);
      }
    }

    if (eligibleIds.isEmpty) {
      return (restoredCount: 0, expiredSkippedCount: expiredSkipped);
    }
    final deviceId = await onboarding.getOrCreateDeviceId();
    final restored = await db.bulkRestoreTransactions(
      ids: eligibleIds,
      deviceId: deviceId,
    );
    return (restoredCount: restored, expiredSkippedCount: expiredSkipped);
  }

  Future<({int updatedCount, int skippedSelfTransferCount})> changeWalletBulk({
    required List<String> transactionIds,
    required Wallet newWallet,
  }) async {
    if (transactionIds.isEmpty) {
      return (updatedCount: 0, skippedSelfTransferCount: 0);
    }
    final deviceId = await onboarding.getOrCreateDeviceId();
    return db.bulkUpdateTransactionWallet(
      ids: transactionIds,
      newWallet: newWallet,
      deviceId: deviceId,
    );
  }

  Future<int> changeDateBulk({
    required List<String> transactionIds,
    required DateTime targetDate,
  }) async {
    if (transactionIds.isEmpty) return 0;
    final deviceId = await onboarding.getOrCreateDeviceId();
    return db.bulkUpdateTransactionDate(
      ids: transactionIds,
      targetDate: targetDate,
      deviceId: deviceId,
    );
  }
}
