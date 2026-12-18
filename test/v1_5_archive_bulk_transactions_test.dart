import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/security/secure_storage_service.dart';
import 'package:si_hemat/features/onboarding/onboarding_service.dart';
import 'package:si_hemat/features/transactions/transaction_service.dart';
import 'package:si_hemat/features/wallets/wallet_service.dart';

class _MemKeyStore implements SecureKeyStore {
  final Map<String, String> _map = {};
  @override
  Future<void> delete(String key) async => _map.remove(key);
  @override
  Future<String?> read(String key) async => _map[key];
  @override
  Future<void> write(String key, String value) async => _map[key] = value;
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID');
  });

  group('v1.5: Transaction Archive Panel & Configurable Retention Window', () {
    test(
      'enforces default 7-day retention limit, blocks expired restore, and respects custom retention setting',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        final keys = _MemKeyStore();
        final onboarding = OnboardingService(db: db, keyStore: keys);
        final txService = TransactionService(
          db: db,
          keyStore: keys,
          onboarding: onboarding,
        );

        // Default is 7 days; setting persists and clamps cleanly
        expect(await txService.loadArchiveRetentionDays(), 7);
        expect(await txService.setArchiveRetentionDays(0), 1);
        expect(await txService.setArchiveRetentionDays(500), 365);
        expect(await txService.setArchiveRetentionDays(7), 7);

        final created = await onboarding.createNewFamily(
          familyName: 'Keluarga Erwin',
          adminName: 'Erwin',
          paydayDay: 25,
          initialCashBalance: 1000000,
        );
        final wallets = await db.getWalletsWithBalance(created.familyId);
        final kas = wallets.first.wallet;
        final cats = await db.watchCategories(created.familyId).first;
        final foodCat = cats.firstWhere((c) => c.type == CategoryType.expense);

        final recentId = await txService.createTransaction(
          familyId: created.familyId,
          sourceWallet: kas,
          categoryId: foodCat.id,
          type: TransactionType.expense,
          amount: 50000,
          date: DateTime(2026, 12, 10, 10, 0),
          merchant: 'Warung Bakso',
        );
        final oldId = await txService.createTransaction(
          familyId: created.familyId,
          sourceWallet: kas,
          categoryId: foodCat.id,
          type: TransactionType.expense,
          amount: 120000,
          date: DateTime(2026, 12, 5, 14, 0),
          merchant: 'Resto Lama',
        );

        final refNow = DateTime(2026, 12, 18, 12, 0);
        // Deleted 2 days ago (within 7 days)
        await txService.deleteTransaction(
          recentId,
          deletedAt: refNow.subtract(const Duration(days: 2)),
        );
        // Deleted 8 days ago (exceeds 7 days!)
        await txService.deleteTransaction(
          oldId,
          deletedAt: refNow.subtract(const Duration(days: 8)),
        );

        final archived = await db.getArchivedTransactions(created.familyId);
        expect(archived.length, 2);
        // Ordered newest deletion first
        expect(archived.first.transaction.id, recentId);
        expect(archived.last.transaction.id, oldId);

        // Verify expiration helpers
        expect(
          TransactionService.isArchiveExpired(
            archived.first.transaction,
            retentionDays: 7,
            now: refNow,
          ),
          isFalse,
        );
        expect(
          TransactionService.formatArchiveRemaining(
            archived.first.transaction,
            retentionDays: 7,
            now: refNow,
          ),
          contains('Sisa 5 hari'),
        );
        expect(
          TransactionService.isArchiveExpired(
            archived.last.transaction,
            retentionDays: 7,
            now: refNow,
          ),
          isTrue,
        );
        expect(
          TransactionService.formatArchiveRemaining(
            archived.last.transaction,
            retentionDays: 7,
            now: refNow,
          ),
          'Kedaluwarsa (>7 hari)',
        );

        // Expired item MUST fail to restore under 7-day limit
        await expectLater(
          txService.restoreTransaction(oldId, now: refNow),
          throwsA(isA<StateError>()),
        );

        // Recent item restores cleanly and updates wallet balance
        await txService.restoreTransaction(recentId, now: refNow);
        final balAfterRecent = (await db.getWalletsWithBalance(created.familyId))
            .firstWhere((w) => w.wallet.id == kas.id)
            .balance;
        expect(balAfterRecent, 950000);

        // Changing retention setting to 14 days makes the 8-day-old item restorable
        await txService.setArchiveRetentionDays(14);
        await txService.restoreTransaction(oldId, now: refNow);
        final balAfterOld = (await db.getWalletsWithBalance(created.familyId))
            .firstWhere((w) => w.wallet.id == kas.id)
            .balance;
        expect(balAfterOld, 830000);

        await db.close();
      },
    );
  });

  group('v1.5: Multi-Select Bulk Edit, Remove & Reactivate', () {
    test(
      'bulk changeWallet updates balances/visibility and skips self-transfers; bulk changeDate preserves local time; bulk delete & bulk restore enforce retention',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        final keys = _MemKeyStore();
        final onboarding = OnboardingService(db: db, keyStore: keys);
        final walletService = WalletService(
          db: db,
          keyStore: keys,
          onboarding: onboarding,
        );
        final txService = TransactionService(
          db: db,
          keyStore: keys,
          onboarding: onboarding,
        );

        final created = await onboarding.createNewFamily(
          familyName: 'Keluarga Erwin',
          adminName: 'Erwin',
          paydayDay: 25,
          initialCashBalance: 1000000,
        );
        final privWalletId = await walletService.createWallet(
          familyId: created.familyId,
          name: 'BCA Pribadi',
          type: WalletType.bank,
          visibility: VisibilityScope.personal,
          initialBalance: 500000,
          color: 0xFF1565C0,
        );
        final allWallets = (await db.getWalletsWithBalance(created.familyId))
            .map((w) => w.wallet)
            .toList();
        final kas = allWallets.firstWhere((w) => w.name == 'Kas Keluarga');
        final bcaPriv = allWallets.firstWhere((w) => w.id == privWalletId);

        final cats = await db.watchCategories(created.familyId).first;
        final foodCat = cats.firstWhere((c) => c.type == CategoryType.expense);
        final salaryCat = cats.firstWhere((c) => c.type == CategoryType.income);

        final expId = await txService.createTransaction(
          familyId: created.familyId,
          sourceWallet: kas,
          categoryId: foodCat.id,
          type: TransactionType.expense,
          amount: 100000,
          date: DateTime(2026, 12, 10, 9, 30),
          merchant: 'Kopi Pagi',
        );
        final incId = await txService.createTransaction(
          familyId: created.familyId,
          sourceWallet: kas,
          categoryId: salaryCat.id,
          type: TransactionType.income,
          amount: 250000,
          date: DateTime(2026, 12, 11, 18, 15),
          merchant: 'Bonus',
        );
        // Transfer from Kas -> BCA Pribadi (moving source wallet to BCA Pribadi would self-transfer -> must skip!)
        final trId = await txService.createTransaction(
          familyId: created.familyId,
          sourceWallet: kas,
          targetWallet: bcaPriv,
          type: TransactionType.transfer,
          amount: 200000,
          date: DateTime(2026, 12, 12, 14, 0),
        );

        // 1. Bulk Change Wallet -> BCA Pribadi
        final moveRes = await txService.changeWalletBulk(
          transactionIds: [expId, incId, trId],
          newWallet: bcaPriv,
        );
        expect(moveRes.updatedCount, 2);
        expect(moveRes.skippedSelfTransferCount, 1);

        // Verify balances:
        // Kas: 1,000,000 - 200,000 (transfer still from Kas) = 800,000
        // BCA Pribadi: 500,000 + 200,000 (transfer in) - 100,000 (exp) + 250,000 (inc) = 850,000
        final balAfterMove = await db.getWalletsWithBalance(created.familyId);
        expect(
          balAfterMove.firstWhere((w) => w.wallet.id == kas.id).balance,
          800000,
        );
        expect(
          balAfterMove.firstWhere((w) => w.wallet.id == bcaPriv.id).balance,
          850000,
        );

        // Verify visibility switched to personal safely!
        final movedExp = await db.getTransactionById(expId);
        expect(movedExp?.walletId, bcaPriv.id);
        expect(movedExp?.visibility, VisibilityScope.personal);

        // 2. Bulk Change Date -> Dec 20, 2026 (preserving original local hour:minute!)
        final dateUpdated = await txService.changeDateBulk(
          transactionIds: [expId, incId],
          targetDate: DateTime(2026, 12, 20),
        );
        expect(dateUpdated, 2);

        final expAfterDate = await db.getTransactionById(expId);
        final incAfterDate = await db.getTransactionById(incId);
        final expDt = DateTime.fromMillisecondsSinceEpoch(
          expAfterDate!.date,
          isUtc: true,
        ).toLocal();
        final incDt = DateTime.fromMillisecondsSinceEpoch(
          incAfterDate!.date,
          isUtc: true,
        ).toLocal();
        expect(expDt, DateTime(2026, 12, 20, 9, 30));
        expect(incDt, DateTime(2026, 12, 20, 18, 15));

        // 3. Bulk Delete & Bulk Restore (with 1 expired + 2 restorable)
        final refNow = DateTime(2026, 12, 25, 10, 0);
        final delRecentCount = await txService.deleteTransactionsBulk(
          [expId, incId],
          deletedAt: refNow.subtract(const Duration(days: 3)),
        );
        expect(delRecentCount, 2);
        await txService.deleteTransaction(
          trId,
          deletedAt: refNow.subtract(const Duration(days: 9)),
        );

        final restoreRes = await txService.restoreTransactionsBulk(
          [expId, incId, trId],
          now: refNow,
        );
        expect(restoreRes.restoredCount, 2);
        expect(restoreRes.expiredSkippedCount, 1);

        expect((await db.getTransactionById(expId))!.isDeleted, isFalse);
        expect((await db.getTransactionById(incId))!.isDeleted, isFalse);
        expect((await db.getTransactionById(trId))!.isDeleted, isTrue);

        await db.close();
      },
    );
  });
}
