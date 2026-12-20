import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/security/secure_storage_service.dart';
import 'package:si_hemat/features/ai_assistant/ai_finance_service.dart';
import 'package:si_hemat/features/ai_assistant/gemini_client.dart';
import 'package:si_hemat/features/ai_assistant/statement_import_service.dart';
import 'package:si_hemat/features/budgets/budget_bill_service.dart';
import 'package:si_hemat/features/family_sync/sync_transport.dart';
import 'package:si_hemat/features/family_sync/wifi_lan_sync_service.dart';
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
  group('v1.6.0 Case 1: Concurrent Bill Payments & Sync Conflict Resolution', () {
    late AppDatabase dbA;
    late AppDatabase dbB;
    late _MemKeyStore keysA;
    late _MemKeyStore keysB;
    late OnboardingService onboardA;
    late OnboardingService onboardB;
    late BudgetBillService budgetA;
    late BudgetBillService budgetB;
    late WifiLanSyncService syncA;
    late WifiLanSyncService syncB;

    setUp(() {
      dbA = AppDatabase(NativeDatabase.memory());
      dbB = AppDatabase(NativeDatabase.memory());
      keysA = _MemKeyStore();
      keysB = _MemKeyStore();
      onboardA = OnboardingService(db: dbA, keyStore: keysA);
      onboardB = OnboardingService(db: dbB, keyStore: keysB);
      budgetA =
          BudgetBillService(db: dbA, keyStore: keysA, onboarding: onboardA);
      budgetB =
          BudgetBillService(db: dbB, keyStore: keysB, onboarding: onboardB);
      syncA = WifiLanSyncService(
        db: dbA,
        keyStore: keysA,
        onboarding: onboardA,
      );
      syncB = WifiLanSyncService(
        db: dbB,
        keyStore: keysB,
        onboarding: onboardB,
      );
    });

    tearDown(() async {
      await syncA.dispose();
      await syncB.dispose();
      await dbA.close();
      await dbB.close();
    });

    test(
      'converges silently to 1 transaction when both devices pay the same bill from the SAME shared wallet',
      () async {
        final famA = await onboardA.createNewFamily(
          familyName: 'Keluarga Test',
          adminName: 'Ayah',
          paydayDay: 25,
          initialCashBalance: 2000000,
          initialBankBalance: 5000000,
        );
        final walletsA = await dbA.getWalletsWithBalance(famA.familyId);
        final bankA =
            walletsA.firstWhere((w) => w.wallet.type == WalletType.bank).wallet;

        final billId = await budgetA.createBill(
          familyId: famA.familyId,
          walletId: bankA.id,
          categoryId: '${famA.familyId}_exp_bills',
          name: 'Listrik PLN',
          amount: 500000,
          dueDay: 20,
          startMonth: DateTime(2026, 12, 1),
        );

        final invite = await onboardA.buildInvitePayload();
        await onboardB.joinFamilyFromQr(
          qrPayloadRaw: invite!.toQrString(),
          memberName: 'Ibu',
        );
        final portA = await syncA.startServerOnly(
          bindAddress: InternetAddress.loopbackIPv4,
        );
        final peerA = await syncB.probeManualPeer(
          host: '127.0.0.1',
          port: portA,
        );

        // Initial sync so both phones have the shared bill & shared wallets
        await syncB.syncWithPeer(peerA);

        final billA = (await dbA.getRecurringBills(
          famA.familyId,
          month: DateTime(2026, 12, 1),
        ))
            .first
            .bill;
        final billB = (await dbB.getRecurringBills(
          famA.familyId,
          month: DateTime(2026, 12, 1),
        ))
            .first
            .bill;
        final bankB = (await dbB.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == bankA.id)
            .wallet;

        // BOTH devices pay offline using the EXACT SAME shared wallet & amount!
        await budgetA.payBill(
          bill: billA,
          wallet: bankA,
          month: DateTime(2026, 12, 1),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await budgetB.payBill(
          bill: billB,
          wallet: bankB,
          month: DateTime(2026, 12, 1),
        );

        final res = await syncB.syncWithPeer(peerA);
        expect(res.billConflicts, isEmpty);

        // Assert ONLY 1 transaction & balance deducted ONCE (5.000.000 - 500.000 = 4.500.000)
        final balA = (await dbA.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == bankA.id)
            .balance;
        final balB = (await dbB.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == bankA.id)
            .balance;
        expect(balA, 4500000);
        expect(balB, 4500000);

        final txsA = await dbA.getTransactionsDetailed(famA.familyId);
        final txsB = await dbB.getTransactionsDetailed(famA.familyId);
        expect(txsA.length, 1);
        expect(txsB.length, 1);
        expect(txsA.first.transaction.id, 'bill_${billId}_2026-12');
      },
    );

    test(
      'detects conflict when 2 devices pay from DIFFERENT shared wallets and cancels the non-chosen wallet on both devices',
      () async {
        final famA = await onboardA.createNewFamily(
          familyName: 'Keluarga Konflik Shared',
          adminName: 'Ayah',
          paydayDay: 25,
          initialCashBalance: 2000000,
          initialBankBalance: 5000000,
        );
        final walletsA = await dbA.getWalletsWithBalance(famA.familyId);
        final cashA =
            walletsA.firstWhere((w) => w.wallet.type == WalletType.cash).wallet;
        final bankA =
            walletsA.firstWhere((w) => w.wallet.type == WalletType.bank).wallet;

        await budgetA.createBill(
          familyId: famA.familyId,
          walletId: bankA.id,
          categoryId: '${famA.familyId}_exp_bills',
          name: 'Internet Rumah',
          amount: 400000,
          dueDay: 15,
          startMonth: DateTime(2026, 12, 1),
        );

        final invite = await onboardA.buildInvitePayload();
        await onboardB.joinFamilyFromQr(
          qrPayloadRaw: invite!.toQrString(),
          memberName: 'Ibu',
        );
        final portA = await syncA.startServerOnly(
          bindAddress: InternetAddress.loopbackIPv4,
        );
        final peerA = await syncB.probeManualPeer(
          host: '127.0.0.1',
          port: portA,
        );
        await syncB.syncWithPeer(peerA);

        final billA = (await dbA.getRecurringBills(
          famA.familyId,
          month: DateTime(2026, 12, 1),
        ))
            .first
            .bill;
        final billB = (await dbB.getRecurringBills(
          famA.familyId,
          month: DateTime(2026, 12, 1),
        ))
            .first
            .bill;
        final walletsB = await dbB.getWalletsWithBalance(famA.familyId);
        final cashB =
            walletsB.firstWhere((w) => w.wallet.id == cashA.id).wallet;

        // Device A pays from Bank, Device B pays from Cash!
        await budgetA.payBill(
          bill: billA,
          wallet: bankA,
          month: DateTime(2026, 12, 1),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await budgetB.payBill(
          bill: billB,
          wallet: cashB,
          month: DateTime(2026, 12, 1),
        );

        final syncRes = await syncB.syncWithPeer(peerA);
        expect(syncRes.billConflicts.length, 1);
        final conflict = syncRes.billConflicts.first;
        expect(conflict.localCandidate.walletId, cashA.id);
        expect(conflict.peerCandidate.walletId, bankA.id);

        // User chooses Device A's Bank (`keepPeer` from B's perspective) -> Cash must be restored!
        final resolveRes = await syncB.applyBillConflictResolutions(
          peer: peerA,
          resolutions: [
            BillConflictResolution(
              conflict: conflict,
              choice: BillConflictChoice.keepPeer,
            ),
          ],
        );
        expect(resolveRes.billConflicts, isEmpty);

        final finalA = await dbA.getWalletsWithBalance(famA.familyId);
        final finalB = await dbB.getWalletsWithBalance(famA.familyId);
        // Bank deducted once (5M -> 4.6M), Cash completely untouched (2M) on BOTH phones!
        expect(
          finalA.firstWhere((w) => w.wallet.id == bankA.id).balance,
          4600000,
        );
        expect(
          finalB.firstWhere((w) => w.wallet.id == bankA.id).balance,
          4600000,
        );
        expect(
          finalA.firstWhere((w) => w.wallet.id == cashA.id).balance,
          2000000,
        );
        expect(
          finalB.firstWhere((w) => w.wallet.id == cashA.id).balance,
          2000000,
        );
      },
    );

    test(
      'detects Personal vs Shared bill payment conflict without leaking personal wallet name and cancels non-chosen wallet across devices',
      () async {
        final famA = await onboardA.createNewFamily(
          familyName: 'Keluarga Talangi',
          adminName: 'Ayah',
          paydayDay: 25,
          initialBankBalance: 5000000,
        );
        final walletSvcA = WalletService(
          db: dbA,
          keyStore: keysA,
          onboarding: onboardA,
        );
        final secretBcaId = await walletSvcA.createWallet(
          familyId: famA.familyId,
          name: 'BCA Rahasia Ayah',
          type: WalletType.bank,
          visibility: VisibilityScope.personal,
          initialBalance: 3000000,
          color: 0xFF6A1B9A,
        );

        final walletsA = await dbA.getWalletsWithBalance(famA.familyId);
        final sharedBankA =
            walletsA.firstWhere((w) => w.wallet.type == WalletType.bank && w.wallet.visibility == VisibilityScope.shared).wallet;
        final secretBca =
            walletsA.firstWhere((w) => w.wallet.id == secretBcaId).wallet;

        await budgetA.createBill(
          familyId: famA.familyId,
          walletId: sharedBankA.id,
          categoryId: '${famA.familyId}_exp_bills',
          name: 'Air PDAM',
          amount: 250000,
          dueDay: 10,
          startMonth: DateTime(2026, 12, 1),
        );

        final invite = await onboardA.buildInvitePayload();
        await onboardB.joinFamilyFromQr(
          qrPayloadRaw: invite!.toQrString(),
          memberName: 'Ibu',
        );
        final portA = await syncA.startServerOnly(
          bindAddress: InternetAddress.loopbackIPv4,
        );
        final peerA = await syncB.probeManualPeer(
          host: '127.0.0.1',
          port: portA,
        );
        await syncB.syncWithPeer(peerA);

        final billA = (await dbA.getRecurringBills(
          famA.familyId,
          month: DateTime(2026, 12, 1),
        ))
            .first
            .bill;
        final billB = (await dbB.getRecurringBills(
          famA.familyId,
          month: DateTime(2026, 12, 1),
        ))
            .first
            .bill;
        final sharedBankB = (await dbB.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == sharedBankA.id)
            .wallet;

        // Device A pays 1 period using Personal Wallet (BCA Rahasia Ayah),
        // while Device B pays using Shared Bank!
        await budgetA.payBill(
          bill: billA,
          wallet: secretBca,
          month: DateTime(2026, 12, 1),
        );
        await budgetB.payBill(
          bill: billB,
          wallet: sharedBankB,
          month: DateTime(2026, 12, 1),
        );

        final syncRes = await syncB.syncWithPeer(peerA);
        expect(syncRes.billConflicts.length, 1);
        final conflict = syncRes.billConflicts.first;

        // Privacy check: Device B MUST NOT see "BCA Rahasia Ayah" or its walletId!
        expect(conflict.peerCandidate.walletScope, VisibilityScope.personal);
        expect(conflict.peerCandidate.walletId, isNull);
        expect(conflict.peerCandidate.walletLabel, 'Dompet Pribadi Ayah');
        expect(
          conflict.peerCandidate.walletLabel.toLowerCase(),
          isNot(contains('bca')),
        );

        // User chooses Shared Bank (`keepLocal` on B) -> Device A's personal payment MUST be cancelled remotely!
        final afterResolve = await syncB.applyBillConflictResolutions(
          peer: peerA,
          resolutions: [
            BillConflictResolution(
              conflict: conflict,
              choice: BillConflictChoice.keepLocal,
            ),
          ],
        );
        expect(afterResolve.billConflicts, isEmpty);

        // Verify Device A's personal BCA Rahasia Ayah balance is 100% restored (3.000.000),
        // and Shared Bank is deducted ONCE (4.750.000) on BOTH phones!
        final finalA = await dbA.getWalletsWithBalance(famA.familyId);
        final finalB = await dbB.getWalletsWithBalance(famA.familyId);
        expect(
          finalA.firstWhere((w) => w.wallet.id == secretBcaId).balance,
          3000000,
        );
        expect(
          finalA.firstWhere((w) => w.wallet.id == sharedBankA.id).balance,
          4750000,
        );
        expect(
          finalB.firstWhere((w) => w.wallet.id == sharedBankA.id).balance,
          4750000,
        );

        // Next sync must produce 0 conflicts
        final followUp = await syncB.syncWithPeer(peerA);
        expect(followUp.billConflicts, isEmpty);
      },
    );

    test(
      'Personal vs Shared conflict when user chooses Personal cancels Shared payment on both devices cleanly',
      () async {
        final famA = await onboardA.createNewFamily(
          familyName: 'Keluarga Pilih Pribadi',
          adminName: 'Ayah',
          paydayDay: 25,
          initialBankBalance: 5000000,
        );
        final walletSvcA = WalletService(
          db: dbA,
          keyStore: keysA,
          onboarding: onboardA,
        );
        final personalBcaId = await walletSvcA.createWallet(
          familyId: famA.familyId,
          name: 'BCA Pribadi Ayah',
          type: WalletType.bank,
          visibility: VisibilityScope.personal,
          initialBalance: 3000000,
          color: 0xFF6A1B9A,
        );
        final walletsA = await dbA.getWalletsWithBalance(famA.familyId);
        final sharedBankA = walletsA
            .firstWhere(
              (w) =>
                  w.wallet.type == WalletType.bank &&
                  w.wallet.visibility == VisibilityScope.shared,
            )
            .wallet;
        final personalBca =
            walletsA.firstWhere((w) => w.wallet.id == personalBcaId).wallet;

        await budgetA.createBill(
          familyId: famA.familyId,
          walletId: sharedBankA.id,
          categoryId: '${famA.familyId}_exp_bills',
          name: 'IPL Perumahan',
          amount: 300000,
          dueDay: 10,
          startMonth: DateTime(2026, 12, 1),
        );

        final invite = await onboardA.buildInvitePayload();
        await onboardB.joinFamilyFromQr(
          qrPayloadRaw: invite!.toQrString(),
          memberName: 'Ibu',
        );
        final portA = await syncA.startServerOnly(
          bindAddress: InternetAddress.loopbackIPv4,
        );
        final peerA = await syncB.probeManualPeer(
          host: '127.0.0.1',
          port: portA,
        );
        await syncB.syncWithPeer(peerA);

        final billA = (await dbA.getRecurringBills(
          famA.familyId,
          month: DateTime(2026, 12, 1),
        ))
            .first
            .bill;
        final billB = (await dbB.getRecurringBills(
          famA.familyId,
          month: DateTime(2026, 12, 1),
        ))
            .first
            .bill;
        final sharedBankB = (await dbB.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == sharedBankA.id)
            .wallet;

        await budgetA.payBill(
          bill: billA,
          wallet: personalBca,
          month: DateTime(2026, 12, 1),
        );
        await budgetB.payBill(
          bill: billB,
          wallet: sharedBankB,
          month: DateTime(2026, 12, 1),
        );

        final syncRes = await syncB.syncWithPeer(peerA);
        expect(syncRes.billConflicts.length, 1);

        // User chooses Device A's Personal payment (`keepPeer` on B) -> Shared Bank payment cancelled on BOTH phones!
        final resolved = await syncB.applyBillConflictResolutions(
          peer: peerA,
          resolutions: [
            BillConflictResolution(
              conflict: syncRes.billConflicts.first,
              choice: BillConflictChoice.keepPeer,
            ),
          ],
        );
        expect(resolved.billConflicts, isEmpty);

        final finalA = await dbA.getWalletsWithBalance(famA.familyId);
        final finalB = await dbB.getWalletsWithBalance(famA.familyId);
        // Shared bank untouched (5.000.000) on BOTH phones!
        expect(
          finalA.firstWhere((w) => w.wallet.id == sharedBankA.id).balance,
          5000000,
        );
        expect(
          finalB.firstWhere((w) => w.wallet.id == sharedBankA.id).balance,
          5000000,
        );
        // Personal BCA on Device A stays paid (3.000.000 - 300.000 = 2.700.000)!
        expect(
          finalA.firstWhere((w) => w.wallet.id == personalBcaId).balance,
          2700000,
        );
      },
    );
  });

  group('v1.6.0 Cases 2 & 3: Owner Self-Transfer Detection & Multi-Wallet Anti-Double', () {
    late AppDatabase db;
    late _MemKeyStore keys;
    late OnboardingService onboarding;
    late WalletService walletService;
    late TransactionService txService;
    late StatementImportService importService;
    late String familyId;
    late Wallet bcaW;
    late Wallet permataW;
    late Wallet mandiriW;
    late Wallet istriW;
    late List<Category> categories;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      keys = _MemKeyStore();
      onboarding = OnboardingService(db: db, keyStore: keys);
      walletService = WalletService(
        db: db,
        keyStore: keys,
        onboarding: onboarding,
      );
      txService = TransactionService(
        db: db,
        keyStore: keys,
        onboarding: onboarding,
      );
      final aiService = AiFinanceService(
        db: db,
        keyStore: keys,
        geminiClient: GeminiInteractionsClient(),
        transactionService: txService,
      );
      importService = StatementImportService(
        db: db,
        aiService: aiService,
        transactionService: txService,
        walletService: walletService,
      );

      final fam = await onboarding.createNewFamily(
        familyName: 'Keluarga Multi Bank',
        adminName: 'Budi',
        paydayDay: 25,
      );
      familyId = fam.familyId;

      final bcaId = await walletService.createWallet(
        familyId: familyId,
        name: 'BCA Pribadi',
        type: WalletType.bank,
        visibility: VisibilityScope.personal,
        initialBalance: 50000000,
        color: 0xFF1565C0,
      );
      final permataId = await walletService.createWallet(
        familyId: familyId,
        name: 'Tabungan Keluarga',
        type: WalletType.bank,
        visibility: VisibilityScope.shared,
        initialBalance: 0,
        color: 0xFF0E7C66,
      );
      final mandiriId = await walletService.createWallet(
        familyId: familyId,
        name: 'Mandiri Pribadi',
        type: WalletType.bank,
        visibility: VisibilityScope.personal,
        initialBalance: 0,
        color: 0xFF283593,
      );
      final istriId = await walletService.createWallet(
        familyId: familyId,
        name: 'Dompet Istri',
        type: WalletType.bank,
        visibility: VisibilityScope.shared,
        initialBalance: 0,
        color: 0xFFAD1457,
      );

      // Configure account holder hints (BCA, Permata, Mandiri share owner "BUDI SANTOSO"; Dompet Istri belongs to "SITI RAHMA")
      await walletService.setBankHint(
        walletId: bcaId,
        bankName: 'BCA',
        last4: '1111',
        accountHolder: 'BUDI SANTOSO',
      );
      await walletService.setBankHint(
        walletId: permataId,
        bankName: 'Permata',
        last4: '2222',
        accountHolder: 'BUDI SANTOSO',
      );
      await walletService.setBankHint(
        walletId: mandiriId,
        bankName: 'Mandiri',
        last4: '3333',
        accountHolder: 'BUDI SANTOSO',
      );
      await walletService.setBankHint(
        walletId: istriId,
        bankName: 'BNI',
        last4: '4444',
        accountHolder: 'SITI RAHMA',
      );

      final allW = await db.getWalletsWithBalance(familyId);
      bcaW = allW.firstWhere((w) => w.wallet.id == bcaId).wallet;
      permataW = allW.firstWhere((w) => w.wallet.id == permataId).wallet;
      mandiriW = allW.firstWhere((w) => w.wallet.id == mandiriId).wallet;
      istriW = allW.firstWhere((w) => w.wallet.id == istriId).wallet;
      categories = await db.watchCategories(familyId).first;
    });

    tearDown(() async {
      await db.close();
    });

    StatementDraftItem makeDraft({
      required String id,
      required String type,
      required int amount,
      required DateTime date,
      required String merchant,
      String? toWalletId,
      String? toWalletName,
    }) {
      return StatementDraftItem(
        tempId: id,
        type: type,
        amount: amount,
        date: date,
        merchant: merchant,
        toWalletId: toWalletId,
        toWalletName: toWalletName,
        fingerprint: StatementImportService.buildFingerprint(
          walletId: bcaW.id,
          date: date,
          type: type,
          amount: amount,
          merchant: merchant,
        ),
      );
    }

    test(
      'Case 2: flags ambiguous owner-name self-transfer with candidate wallets, auto-promotes unique owner match, and ignores regular expenses',
      () async {
        final drafts = [
          // 1. Ambiguous self-transfer: only shows "BUDI SANTOSO" without bank name (matches Permata & Mandiri!)
          makeDraft(
            id: 'd1',
            type: TransactionType.expense,
            amount: 13000000,
            date: DateTime(2026, 12, 4),
            merchant: 'TRSF E-BANKING DB BUDI SANTOSO',
          ),
          // 2. Unique owner match: "SITI RAHMA" belongs solely to Dompet Istri -> auto Transfer!
          makeDraft(
            id: 'd2',
            type: TransactionType.expense,
            amount: 2500000,
            date: DateTime(2026, 12, 5),
            merchant: 'BI-FAST TRANSFER SITI RAHMA',
          ),
          // 3. Bank + owner disambiguation: mentions "MANDIRI" + "BUDI SANTOSO" -> auto Transfer to Mandiri!
          makeDraft(
            id: 'd3',
            type: TransactionType.expense,
            amount: 1000000,
            date: DateTime(2026, 12, 6),
            merchant: 'TRSF KE MANDIRI BUDI SANTOSO',
          ),
          // 4. Normal grocery expense -> must NOT be flagged!
          makeDraft(
            id: 'd4',
            type: TransactionType.expense,
            amount: 150000,
            date: DateTime(2026, 12, 7),
            merchant: 'SUPERINDO GROCERY',
          ),
        ];

        final result = await importService.applyDeduplication(
          familyId: familyId,
          walletId: bcaW.id,
          items: drafts,
          detectedAccountHolder: 'BUDI SANTOSO',
        );

        // d1: flagged as suspected self-transfer with Permata & Mandiri as candidates (NOT Dompet Istri)
        expect(result[0].type, TransactionType.expense);
        expect(result[0].isSelfTransferSuspected, isTrue);
        expect(result[0].candidateWalletIds, containsAll([permataW.id, mandiriW.id]));
        expect(result[0].candidateWalletIds, isNot(contains(istriW.id)));

        // d2: auto-promoted to Transfer -> Dompet Istri
        expect(result[1].type, TransactionType.transfer);
        expect(result[1].toWalletId, istriW.id);
        expect(result[1].isSelfTransferSuspected, isFalse);

        // d3: disambiguated by bank name -> Transfer -> Mandiri Pribadi
        expect(result[2].type, TransactionType.transfer);
        expect(result[2].toWalletId, mandiriW.id);
        expect(result[2].isSelfTransferSuspected, isFalse);

        // d4: normal expense untouched
        expect(result[3].type, TransactionType.expense);
        expect(result[3].isSelfTransferSuspected, isFalse);
      },
    );

    test(
      'Case 3 (Forward 3-Wallet Upload): prevents double-counting when Wallet 2 & Wallet 3 statements are uploaded after Wallet 1 transfers',
      () async {
        final allWallets =
            (await db.getWalletsWithBalance(familyId)).map((w) => w.wallet).toList();

        // Step 1: Upload Wallet 1 (BCA) -> 2x Transfer to Wallet 2 (Permata) + 1x Transfer to Wallet 3 (Mandiri)
        final bcaDrafts = [
          makeDraft(
            id: 'b1',
            type: TransactionType.transfer,
            amount: 4000000,
            date: DateTime(2026, 12, 4),
            merchant: 'Transfer ke Tabungan 1',
            toWalletId: permataW.id,
            toWalletName: permataW.name,
          ),
          makeDraft(
            id: 'b2',
            type: TransactionType.transfer,
            amount: 4000000,
            date: DateTime(2026, 12, 11),
            merchant: 'Transfer ke Tabungan 2',
            toWalletId: permataW.id,
            toWalletName: permataW.name,
          ),
          makeDraft(
            id: 'b3',
            type: TransactionType.transfer,
            amount: 1000000,
            date: DateTime(2026, 12, 5),
            merchant: 'Transfer ke Mandiri',
            toWalletId: mandiriW.id,
            toWalletName: mandiriW.name,
          ),
        ];

        await importService.commitSelectedItems(
          familyId: familyId,
          targetWallet: bcaW,
          allWallets: allWallets,
          allCategories: categories,
          items: bcaDrafts,
        );

        // Step 2: Upload Wallet 2 (Permata) statement:
        // Contains the 2 incoming transfers from BCA (one posted +1 day later on Dec 12!)
        // PLUS 1 genuine external income of the SAME amount Rp 4.000.000 on Dec 4!
        final permataDrafts = [
          makeDraft(
            id: 'p1',
            type: TransactionType.income,
            amount: 4000000,
            date: DateTime(2026, 12, 4),
            merchant: 'CR TRSF BUDI SANTOSO',
          ),
          makeDraft(
            id: 'p2',
            type: TransactionType.income,
            amount: 4000000,
            date: DateTime(2026, 12, 12), // ±1 day posting date difference!
            merchant: 'CR TRSF BUDI SANTOSO',
          ),
          makeDraft(
            id: 'p3',
            type: TransactionType.income,
            amount: 4000000,
            date: DateTime(2026, 12, 4),
            merchant: 'PEMBAYARAN KLIEN PT MAJU',
          ),
        ];

        final dedupPermata = await importService.applyDeduplication(
          familyId: familyId,
          walletId: permataW.id,
          items: permataDrafts,
        );

        // First 2 match the 2 BCA->Permata transfers -> automatically marked duplicate & unchecked!
        expect(dedupPermata[0].isDuplicate, isTrue);
        expect(dedupPermata[0].selected, isFalse);
        expect(dedupPermata[0].duplicateReason, contains('BCA Pribadi'));

        expect(dedupPermata[1].isDuplicate, isTrue);
        expect(dedupPermata[1].selected, isFalse);
        expect(dedupPermata[1].duplicateReason, contains('BCA Pribadi'));

        // 3rd is genuine external income (pool exhausted) -> stays selected!
        expect(dedupPermata[2].isDuplicate, isFalse);
        expect(dedupPermata[2].selected, isTrue);

        await importService.commitSelectedItems(
          familyId: familyId,
          targetWallet: permataW,
          allWallets: allWallets,
          allCategories: categories,
          items: dedupPermata,
        );

        // Step 3: Upload Wallet 3 (Mandiri) statement with 1 incoming Rp 1.000.000
        final mandiriDrafts = [
          makeDraft(
            id: 'm1',
            type: TransactionType.income,
            amount: 1000000,
            date: DateTime(2026, 12, 5),
            merchant: 'CR BI-FAST BUDI SANTOSO',
          ),
        ];
        final dedupMandiri = await importService.applyDeduplication(
          familyId: familyId,
          walletId: mandiriW.id,
          items: mandiriDrafts,
        );
        expect(dedupMandiri[0].isDuplicate, isTrue);
        expect(dedupMandiri[0].selected, isFalse);

        // Verify EXACT balances across ALL 3 wallets (zero double-counting!)
        final finalBalances = await db.getWalletsWithBalance(familyId);
        // BCA: 50M - 4M - 4M - 1M = 41M
        expect(
          finalBalances.firstWhere((w) => w.wallet.id == bcaW.id).balance,
          41000000,
        );
        // Permata: 4M + 4M (from BCA) + 4M (external client) = 12M (NOT 20M!)
        expect(
          finalBalances.firstWhere((w) => w.wallet.id == permataW.id).balance,
          12000000,
        );
        // Mandiri: 1M (from BCA) = 1M (NOT 2M!)
        expect(
          finalBalances.firstWhere((w) => w.wallet.id == mandiriW.id).balance,
          1000000,
        );
      },
    );

    test(
      'Case 3 (Reverse Order Upload): reconciles Wallet 2 temporary incomes into clean Transfers when Wallet 1 is uploaded second',
      () async {
        final allWallets =
            (await db.getWalletsWithBalance(familyId)).map((w) => w.wallet).toList();

        // Step 1: User uploads Wallet 2 (Permata) FIRST -> saved as 2 `income` rows
        final permataFirst = [
          makeDraft(
            id: 'pf1',
            type: TransactionType.income,
            amount: 4000000,
            date: DateTime(2026, 12, 4),
            merchant: 'CR TRSF MASUK',
          ),
          makeDraft(
            id: 'pf2',
            type: TransactionType.income,
            amount: 4000000,
            date: DateTime(2026, 12, 11),
            merchant: 'CR TRSF MASUK',
          ),
        ];
        await importService.commitSelectedItems(
          familyId: familyId,
          targetWallet: permataW,
          allWallets: allWallets,
          allCategories: categories,
          items: permataFirst,
        );

        // Step 2: User uploads Wallet 1 (BCA) SECOND -> statement only shows "TRSF BUDI SANTOSO"
        final bcaSecond = [
          makeDraft(
            id: 'bs1',
            type: TransactionType.expense,
            amount: 4000000,
            date: DateTime(2026, 12, 4),
            merchant: 'TRSF E-BANKING DB BUDI SANTOSO',
          ),
          makeDraft(
            id: 'bs2',
            type: TransactionType.expense,
            amount: 4000000,
            date: DateTime(2026, 12, 11),
            merchant: 'TRSF E-BANKING DB BUDI SANTOSO',
          ),
        ];

        final dedupBca = await importService.applyDeduplication(
          familyId: familyId,
          walletId: bcaW.id,
          items: bcaSecond,
          detectedAccountHolder: 'BUDI SANTOSO',
        );

        // Both MUST auto-resolve to Transfer -> Tabungan Keluarga AND carry mergeExistingIncomeId!
        for (final item in dedupBca) {
          expect(item.type, TransactionType.transfer);
          expect(item.toWalletId, permataW.id);
          expect(item.mergeExistingIncomeId, isNotNull);
          expect(item.selected, isTrue);
        }

        await importService.commitSelectedItems(
          familyId: familyId,
          targetWallet: bcaW,
          allWallets: allWallets,
          allCategories: categories,
          items: dedupBca,
        );

        // Final balances: BCA = 42M (50M - 8M), Permata = 8M (NOT 16M!), monthly shared income = 0!
        final finalBalances = await db.getWalletsWithBalance(familyId);
        expect(
          finalBalances.firstWhere((w) => w.wallet.id == bcaW.id).balance,
          42000000,
        );
        expect(
          finalBalances.firstWhere((w) => w.wallet.id == permataW.id).balance,
          8000000,
        );
        final summary = await db.getMonthlySummary(
          familyId,
          month: DateTime(2026, 12, 1),
          visibilityFilter: VisibilityScope.shared,
        );
        expect(summary.totalIncome, 0);
      },
    );
  });
}
