import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/security/secure_storage_service.dart';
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
  group('v1.5.1 Cross-Visibility Transfer Sync & Recovery', () {
    late AppDatabase dbA;
    late AppDatabase dbB;
    late _MemKeyStore keysA;
    late _MemKeyStore keysB;
    late OnboardingService onboardA;
    late OnboardingService onboardB;
    late WalletService walletA;
    late TransactionService txA;
    late TransactionService txB;
    late WifiLanSyncService syncA;
    late WifiLanSyncService syncB;

    setUp(() {
      dbA = AppDatabase(NativeDatabase.memory());
      dbB = AppDatabase(NativeDatabase.memory());
      keysA = _MemKeyStore();
      keysB = _MemKeyStore();
      onboardA = OnboardingService(db: dbA, keyStore: keysA);
      onboardB = OnboardingService(db: dbB, keyStore: keysB);
      walletA = WalletService(db: dbA, keyStore: keysA, onboarding: onboardA);
      txA = TransactionService(db: dbA, keyStore: keysA, onboarding: onboardA);
      txB = TransactionService(db: dbB, keyStore: keysB, onboarding: onboardB);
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
      'syncs Personal->Shared inflows & Shared->Personal outflows with exact balance parity, zero personal leak, and owner transfer protection',
      () async {
        // 1. Setup Device A (Suami) with 2 Shared wallets and 2 Personal wallets
        final famA = await onboardA.createNewFamily(
          familyName: 'Keluarga Harmonis',
          adminName: 'Ayah',
          paydayDay: 25,
        );

        final tabunganId = await walletA.createWallet(
          familyId: famA.familyId,
          name: 'Tabungan Keluarga',
          type: WalletType.bank,
          visibility: VisibilityScope.shared,
          initialBalance: 0,
          color: 0xFF0E7C66,
        );
        final permataSharedId = await walletA.createWallet(
          familyId: famA.familyId,
          name: 'Bank Bersama',
          type: WalletType.bank,
          visibility: VisibilityScope.shared,
          initialBalance: 175734,
          color: 0xFF1565C0,
        );
        final bcaPersonalId = await walletA.createWallet(
          familyId: famA.familyId,
          name: 'BCA Pribadi Ayah',
          type: WalletType.bank,
          visibility: VisibilityScope.personal,
          initialBalance: 2682515,
          color: 0xFF6A1B9A,
        );
        final mandiriPersonalId = await walletA.createWallet(
          familyId: famA.familyId,
          name: 'Mandiri Pribadi Ayah',
          type: WalletType.bank,
          visibility: VisibilityScope.personal,
          initialBalance: 139138,
          color: 0xFF283593,
        );

        final walletsA = await dbA.getWalletsWithBalance(famA.familyId);
        Wallet byIdA(String id) =>
            walletsA.firstWhere((w) => w.wallet.id == id).wallet;

        final tabungan = byIdA(tabunganId);
        final bankBersama = byIdA(permataSharedId);
        final bcaPersonal = byIdA(bcaPersonalId);
        final mandiriPersonal = byIdA(mandiriPersonalId);

        // Personal-only income & expense + Personal -> Personal transfer (MUST NEVER sync!)
        await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: bcaPersonal,
          categoryId: '${famA.familyId}_inc_salary',
          type: TransactionType.income,
          amount: 50000000,
          date: DateTime(2026, 12, 1),
          merchant: 'Gaji Rahasia Ayah',
        );
        await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: bcaPersonal,
          categoryId: '${famA.familyId}_exp_leisure',
          type: TransactionType.expense,
          amount: 250000,
          date: DateTime(2026, 12, 2),
          merchant: 'Hobi Pribadi',
        );
        await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: bcaPersonal,
          targetWallet: mandiriPersonal,
          type: TransactionType.transfer,
          amount: 1000000,
          date: DateTime(2026, 12, 3),
          merchant: 'Transfer Pribadi Internal',
        );

        // Cross-visibility inflows: Personal -> Shared (must sync as shared income!)
        final deposit1Id = await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: bcaPersonal,
          targetWallet: tabungan,
          type: TransactionType.transfer,
          amount: 13000000,
          date: DateTime(2026, 12, 4),
          merchant: 'Transfer dari BCA Pribadi Ayah',
          note: 'Setoran bulanan dari BCA Pribadi Ayah',
        );
        await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: bcaPersonal,
          targetWallet: tabungan,
          type: TransactionType.transfer,
          amount: 4000000,
          date: DateTime(2026, 12, 5),
          merchant: 'Setoran Tabungan',
        );
        await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: bcaPersonal,
          targetWallet: bankBersama,
          type: TransactionType.transfer,
          amount: 4750000,
          date: DateTime(2026, 12, 6),
          merchant: 'Top-up Operasional Rumah',
        );

        // Cross-visibility outflow: Shared -> Personal (must sync as shared expense!)
        await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: bankBersama,
          targetWallet: bcaPersonal,
          type: TransactionType.transfer,
          amount: 500000,
          date: DateTime(2026, 12, 7),
          merchant: 'Reimburse Ayah',
        );

        // Shared expenses
        await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: tabungan,
          categoryId: '${famA.familyId}_exp_bills',
          type: TransactionType.expense,
          amount: 1150000,
          date: DateTime(2026, 12, 8),
          merchant: 'Tagihan Rutin',
        );
        await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: bankBersama,
          categoryId: '${famA.familyId}_exp_shopping',
          type: TransactionType.expense,
          amount: 1014508,
          date: DateTime(2026, 12, 9),
          merchant: 'Belanja Bulanan',
        );

        // Check local Keluarga filter on Device A includes cross-visibility transfers
        // but excludes Personal -> Personal and personal-only transactions
        final sharedViewA = await dbA.getTransactionsDetailed(
          famA.familyId,
          visibilityFilter: VisibilityScope.shared,
        );
        expect(sharedViewA.any((t) => t.transaction.id == deposit1Id), isTrue);
        expect(
          sharedViewA.any((t) => t.transaction.merchant == 'Gaji Rahasia Ayah'),
          isFalse,
        );
        expect(
          sharedViewA.any(
            (t) => t.transaction.merchant == 'Transfer Pribadi Internal',
          ),
          isFalse,
        );

        // 2. Device B (Ibu) joins via QR and syncs with Device A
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

        // Verify EXACT shared wallet balance parity between Device A and Device B!
        final finalWalletsA = await dbA.getWalletsWithBalance(famA.familyId);
        final finalWalletsB = await dbB.getWalletsWithBalance(famA.familyId);

        final tabA =
            finalWalletsA.firstWhere((w) => w.wallet.id == tabunganId).balance;
        final tabB =
            finalWalletsB.firstWhere((w) => w.wallet.id == tabunganId).balance;
        final permA = finalWalletsA
            .firstWhere((w) => w.wallet.id == permataSharedId)
            .balance;
        final permB = finalWalletsB
            .firstWhere((w) => w.wallet.id == permataSharedId)
            .balance;

        // Tabungan: 0 + 13.000.000 + 4.000.000 - 1.150.000 = 15.850.000
        expect(tabA, 15850000);
        expect(tabB, tabA);

        // Bank Bersama: 175.734 + 4.750.000 - 500.000 - 1.014.508 = 3.411.226
        expect(permA, 3411226);
        expect(permB, permA);

        // Verify ZERO personal wallet or personal-only transaction leakage to Device B
        expect(
          finalWalletsB.any(
            (w) =>
                w.wallet.id == bcaPersonalId ||
                w.wallet.id == mandiriPersonalId,
          ),
          isFalse,
        );

        final txListB = await dbB.getTransactionsDetailed(famA.familyId);
        for (final item in txListB) {
          final text =
              '${item.transaction.merchant ?? ''} ${item.transaction.note ?? ''}'
                  .toLowerCase();
          expect(text, isNot(contains('bca pribadi ayah')));
          expect(text, isNot(contains('mandiri pribadi ayah')));
          expect(text, isNot(contains('gaji rahasia')));
          expect(text, isNot(contains('hobi pribadi')));
          expect(text, isNot(contains('transfer pribadi internal')));
        }

        // Verify deposit1 arrived on Device B as a shared income projection
        final deposit1OnB =
            txListB.firstWhere((t) => t.transaction.id == deposit1Id);
        expect(deposit1OnB.transaction.type, TransactionType.income);
        expect(deposit1OnB.transaction.walletId, tabunganId);
        expect(deposit1OnB.transaction.toWalletId, isNull);
        expect(deposit1OnB.transaction.source, TransactionSource.syncCrossIn);
        expect(deposit1OnB.transaction.merchant, 'Transfer Masuk dari Ayah');

        // 3. Round-trip safety: Device B edits synced deposit1 AND makes her own
        // Personal (Ibu) -> Tabungan Keluarga transfer!
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await txB.updateTransaction(
          transactionId: deposit1Id,
          sourceWallet:
              finalWalletsB.firstWhere((w) => w.wallet.id == tabunganId).wallet,
          categoryId: '${famA.familyId}_inc_other',
          type: TransactionType.income,
          amount: 13000000,
          date: DateTime(2026, 12, 4),
          merchant: 'Catatan Ibu',
        );

        final personalB = finalWalletsB
            .firstWhere((w) => w.wallet.visibility == VisibilityScope.personal)
            .wallet;
        await txB.createTransaction(
          familyId: famA.familyId,
          sourceWallet: personalB,
          targetWallet:
              finalWalletsB.firstWhere((w) => w.wallet.id == tabunganId).wallet,
          type: TransactionType.transfer,
          amount: 2000000,
          date: DateTime(2026, 12, 10),
          merchant: 'Setoran Ibu',
        );

        final bcaBalBeforeRoundTrip = finalWalletsA
            .firstWhere((w) => w.wallet.id == bcaPersonalId)
            .balance;

        // Sync B -> A (full sync)
        await syncB.syncWithPeer(peerA, fullSync: true);

        // Device A's original deposit1 MUST remain a personal 2-wallet transfer!
        final deposit1OnA = await dbA.getTransactionById(deposit1Id);
        expect(deposit1OnA, isNotNull);
        expect(deposit1OnA!.type, TransactionType.transfer);
        expect(deposit1OnA.walletId, bcaPersonalId);
        expect(deposit1OnA.toWalletId, tabunganId);
        expect(deposit1OnA.visibility, VisibilityScope.personal);

        // Device A's personal BCA balance MUST remain completely untouched!
        final afterRoundTripA = await dbA.getWalletsWithBalance(famA.familyId);
        expect(
          afterRoundTripA
              .firstWhere((w) => w.wallet.id == bcaPersonalId)
              .balance,
          bcaBalBeforeRoundTrip,
        );

        // Device A MUST have received Ibu's Rp 2.000.000 deposit into Tabungan Keluarga!
        final tabAfterA = afterRoundTripA
            .firstWhere((w) => w.wallet.id == tabunganId)
            .balance;
        final tabAfterB = (await dbB.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == tabunganId)
            .balance;
        expect(tabAfterA, 17850000);
        expect(tabAfterB, 17850000);
      },
    );

    test(
      'already-synced peers self-heal old Personal->Shared transfers on normal Sync, and propagate soft-delete & restore',
      () async {
        final famA = await onboardA.createNewFamily(
          familyName: 'Keluarga Upgrade',
          adminName: 'Papa',
          paydayDay: 28,
          initialBankBalance: 0,
        );
        final walletsA = await dbA.getWalletsWithBalance(famA.familyId);
        final sharedBank =
            walletsA.firstWhere((w) => w.wallet.type == WalletType.bank).wallet;
        final personalA = walletsA
            .firstWhere((w) => w.wallet.visibility == VisibilityScope.personal)
            .wallet;

        // Create an older Personal -> Shared transfer
        final oldTransferId = await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: personalA,
          targetWallet: sharedBank,
          type: TransactionType.transfer,
          amount: 10250000,
          date: DateTime(2026, 12, 1),
          merchant: 'Setoran Tabungan',
        );

        final invite = await onboardA.buildInvitePayload();
        await onboardB.joinFamilyFromQr(
          qrPayloadRaw: invite!.toQrString(),
          memberName: 'Mama',
        );

        final portA = await syncA.startServerOnly(
          bindAddress: InternetAddress.loopbackIPv4,
        );
        final peerA = await syncB.probeManualPeer(
          host: '127.0.0.1',
          port: portA,
        );

        // Simulate v1.5.0 state: peer watermark on Device B is ALREADY in the future
        // (newer than oldTransferId.updatedAt), yet Device B never received oldTransferId!
        final futureTs =
            DateTime.now().toUtc().millisecondsSinceEpoch + 3600000;
        await dbB.upsertSyncPeer(
          peerDeviceId: peerA.deviceId,
          peerName: peerA.name,
          lastSyncedAt: futureTs,
          lastIp: '127.0.0.1',
        );

        // Normal 1-tap sync (fullSync: false) MUST self-heal oldTransferId AND sharedBank!
        await syncB.syncWithPeer(peerA);

        final balB1 = (await dbB.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == sharedBank.id)
            .balance;
        expect(balB1, 10250000);

        // Subsequent syncs settle cleanly and are 100% idempotent (never double-count)
        await syncB.syncWithPeer(peerA);
        final resIdempotent = await syncB.syncWithPeer(peerA);
        expect(resIdempotent.receivedApplied, 0);
        final balBIdempotent = (await dbB.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == sharedBank.id)
            .balance;
        expect(balBIdempotent, 10250000);

        // Soft-delete on Device A -> propagates to Device B!
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await txA.deleteTransaction(oldTransferId);
        await syncB.syncWithPeer(peerA);

        final balBDeleted = (await dbB.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == sharedBank.id)
            .balance;
        expect(balBDeleted, 0);

        // Restore from Archive on Device A -> propagates back to Device B!
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await txA.restoreTransaction(oldTransferId);
        await syncB.syncWithPeer(peerA);

        final balBRestored = (await dbB.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == sharedBank.id)
            .balance;
        expect(balBRestored, 10250000);
      },
    );

    test(
      'changing wallet visibility from Personal to Shared cascades to its transactions so they sync to peer',
      () async {
        final famA = await onboardA.createNewFamily(
          familyName: 'Keluarga Cascade',
          adminName: 'Admin',
          paydayDay: 25,
        );
        final wId = await walletA.createWallet(
          familyId: famA.familyId,
          name: 'Rekening Baru',
          type: WalletType.bank,
          visibility: VisibilityScope.personal,
          initialBalance: 0,
          color: 0xFF00838F,
        );
        final createdWallet = (await dbA.getWalletsWithBalance(famA.familyId))
            .firstWhere((w) => w.wallet.id == wId)
            .wallet;

        final incId = await txA.createTransaction(
          familyId: famA.familyId,
          sourceWallet: createdWallet,
          categoryId: '${famA.familyId}_inc_salary',
          type: TransactionType.income,
          amount: 5000000,
          date: DateTime(2026, 12, 10),
          merchant: 'Pemasukan Awal',
        );

        expect(
          (await dbA.getTransactionById(incId))!.visibility,
          VisibilityScope.personal,
        );

        // User switches wallet from Personal -> Shared
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await walletA.updateWallet(
          walletId: wId,
          name: 'Rekening Baru',
          type: WalletType.bank,
          visibility: VisibilityScope.shared,
          initialBalance: 0,
          color: 0xFF00838F,
        );

        expect(
          (await dbA.getTransactionById(incId))!.visibility,
          VisibilityScope.shared,
        );

        // Sync to Device B -> Device B receives both the wallet and its income!
        final invite = await onboardA.buildInvitePayload();
        await onboardB.joinFamilyFromQr(
          qrPayloadRaw: invite!.toQrString(),
          memberName: 'Pasangan',
        );
        final portA = await syncA.startServerOnly(
          bindAddress: InternetAddress.loopbackIPv4,
        );
        final peerA = await syncB.probeManualPeer(
          host: '127.0.0.1',
          port: portA,
        );
        await syncB.syncWithPeer(peerA);

        final walletsB = await dbB.getWalletsWithBalance(famA.familyId);
        expect(
          walletsB.firstWhere((w) => w.wallet.id == wId).balance,
          5000000,
        );
      },
    );
  });
}
