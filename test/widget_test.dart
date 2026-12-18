import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:si_hemat/app/providers.dart';
import 'package:si_hemat/app/theme/app_theme.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/security/app_lock_service.dart';
import 'package:si_hemat/core/security/secure_storage_service.dart';
import 'package:si_hemat/features/ai_assistant/ai_chat_input_screen.dart';
import 'package:si_hemat/features/ai_assistant/ai_models.dart';
import 'package:si_hemat/features/ai_assistant/ai_statement_import_screen.dart';
import 'package:si_hemat/features/budgets/bill_notification_service.dart';
import 'package:si_hemat/features/google_drive/google_drive_models.dart';
import 'package:si_hemat/features/google_drive/google_drive_settings_screen.dart';
import 'package:si_hemat/features/settings/security_backup_screen.dart';
import 'package:si_hemat/features/transactions/transaction_archive_screen.dart';
import 'package:si_hemat/features/transactions/transactions_tab.dart';
import 'package:si_hemat/main.dart';

class _TestKeyStore implements SecureKeyStore {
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

  testWidgets('Shows Si-Hemat onboarding screen when no family exists',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureKeyStoreProvider.overrideWithValue(_TestKeyStore()),
          activeFamilyProvider.overrideWith((ref) => Stream.value(null)),
          appLockStatusProvider.overrideWith(
            (ref) async => const AppLockStatus(
              lockEnabled: false,
              biometricEnabled: false,
              biometricAvailable: false,
            ),
          ),
        ],
        child: const SiHematApp(),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Si-Hemat'), findsOneWidget);
    expect(find.text('Siapkan Buku Keluarga'), findsOneWidget);
    expect(find.text('Gabung Keluarga'), findsOneWidget);
  });

  testWidgets('Shows Dashboard with Hide Balance toggle when family exists',
      (WidgetTester tester) async {
    const now = 1764000000000;
    const mockFamily = Family(
      id: 'fam-1',
      name: 'Keluarga Erwin',
      paydayDay: 25,
      currency: 'IDR',
      createdAt: now,
      updatedAt: now,
      updatedByDeviceId: 'dev-1',
      isDeleted: false,
    );
    const mockWallet = Wallet(
      id: 'w-1',
      familyId: 'fam-1',
      ownerMemberId: 'm-1',
      name: 'Kas Keluarga',
      type: WalletType.cash,
      visibility: VisibilityScope.shared,
      initialBalance: 1500000,
      icon: 'payments',
      color: 0xFF0E7C66,
      createdAt: now,
      updatedAt: now,
      updatedByDeviceId: 'dev-1',
      isDeleted: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureKeyStoreProvider.overrideWithValue(_TestKeyStore()),
          activeFamilyProvider.overrideWith((ref) => Stream.value(mockFamily)),
          syncPeersProvider.overrideWith((ref) => Stream.value(const [])),
          familyMembersProvider.overrideWith((ref) => Stream.value(const [])),
          walletsWithBalanceProvider.overrideWith(
            (ref) => Stream.value(
              const [WalletWithBalance(wallet: mockWallet, balance: 1500000)],
            ),
          ),
          allWalletsWithBalanceProvider.overrideWith(
            (ref) => Stream.value(
              const [WalletWithBalance(wallet: mockWallet, balance: 1500000)],
            ),
          ),
          currentMonthSummaryProvider.overrideWith(
            (ref) => Stream.value(
              const MonthlyCashflowSummary(
                totalIncome: 5000000,
                totalExpense: 1200000,
                transactionCount: 4,
              ),
            ),
          ),
          selectedMonthSummaryProvider.overrideWith(
            (ref) => Stream.value(
              const MonthlyCashflowSummary(
                totalIncome: 5000000,
                totalExpense: 1200000,
                transactionCount: 4,
              ),
            ),
          ),
          recentTransactionsProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          filteredTransactionsProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          dueBillsAlertProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          budgetsProgressProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          recurringBillsProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          monthlyReportProvider.overrideWith(
            (ref) => Stream.value(null),
          ),
          reportTransactionsProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          appLockStatusProvider.overrideWith(
            (ref) async => const AppLockStatus(
              lockEnabled: false,
              biometricEnabled: false,
              biometricAvailable: false,
            ),
          ),
        ],
        child: const SiHematApp(),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Keluarga Erwin'), findsOneWidget);
    expect(find.text('Rp 1.500.000'), findsWidgets);
    expect(find.text('Chat AI'), findsOneWidget);
    expect(find.text('Scan Struk'), findsOneWidget);
    expect(find.text('Sync Wi-Fi'), findsOneWidget);

    // Toggle Hide Balance
    await tester.tap(find.byTooltip('Sembunyikan Saldo'));
    await tester.pumpAndSettle();

    expect(find.text('Rp ••••••'), findsWidgets);
  });

  testWidgets(
      'v1.3.1: AiChatInputScreen renders Suara & Buat Draft Transaksi buttons cleanly in Dark & Light themes without RenderFlex overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final theme in [AppTheme.dark(), AppTheme.light()]) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(_TestKeyStore()),
            aiConfigProvider.overrideWith(
              (ref) async => const AiConfig(
                provider: AiProviderType.nineRouter,
                apiKey: '',
                model: '',
                nineRouterBaseUrl: 'http://192.168.1.10:20128/v1',
                nineRouterApiKey: 'sk-test',
                nineRouterModel: 'sihemat-fast',
              ),
            ),
            allWalletsWithBalanceProvider.overrideWith(
              (ref) => Stream.value(const []),
            ),
            categoriesProvider.overrideWith((ref) => Stream.value(const [])),
          ],
          child: MaterialApp(
            theme: theme,
            home: const AiChatInputScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final voiceFinder = find.text('Suara');
      final draftFinder = find.text('Buat Draft Transaksi');
      expect(voiceFinder, findsOneWidget);
      expect(draftFinder, findsOneWidget);
      expect(tester.getSize(voiceFinder).width, greaterThan(20));
      expect(tester.getSize(draftFinder).width, greaterThan(50));
    }
  });

  testWidgets(
      'v1.3.1: AiStatementImportScreen renders File, Galeri & Foto buttons cleanly without RenderFlex overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const now = 1764000000000;
    const mockWallet = Wallet(
      id: 'w-1',
      familyId: 'fam-1',
      ownerMemberId: 'm-1',
      name: 'Mandiri Pribadi',
      type: WalletType.bank,
      visibility: VisibilityScope.personal,
      initialBalance: 1000000,
      icon: 'account_balance',
      color: 0xFF0E7C66,
      createdAt: now,
      updatedAt: now,
      updatedByDeviceId: 'dev-1',
      isDeleted: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureKeyStoreProvider.overrideWithValue(_TestKeyStore()),
          aiConfigProvider.overrideWith(
            (ref) async => const AiConfig(
              provider: AiProviderType.nineRouter,
              apiKey: '',
              model: '',
              nineRouterBaseUrl: 'http://192.168.1.10:20128/v1',
              nineRouterApiKey: 'sk-test',
              nineRouterModel: 'sihemat-fast',
            ),
          ),
          allWalletsWithBalanceProvider.overrideWith(
            (ref) => Stream.value(
              const [WalletWithBalance(wallet: mockWallet, balance: 1000000)],
            ),
          ),
          categoriesProvider.overrideWith((ref) => Stream.value(const [])),
          walletBankHintsProvider.overrideWith((ref) async => const {}),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const AiStatementImportScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final fileFinder = find.text('Pilih File Mutasi (PDF / JPG / PNG)');
    final galleryFinder = find.text('Dari Galeri (1–10)');
    final cameraFinder = find.text('Foto');
    expect(fileFinder, findsOneWidget);
    expect(galleryFinder, findsOneWidget);
    expect(cameraFinder, findsOneWidget);
    expect(tester.getSize(galleryFinder).width, greaterThan(40));
    expect(tester.getSize(cameraFinder).width, greaterThan(20));
  });

  testWidgets(
      'v1.4.0: GoogleDriveSettingsScreen renders cleanly on 360dp screen',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureKeyStoreProvider.overrideWithValue(_TestKeyStore()),
          driveBridgeConfigProvider.overrideWith(
            (ref) async => const DriveBridgeConfig(
              mode: DriveBridgeMode.appsScript,
              endpointUrl: '',
              authToken: '',
              folderName: 'Si-Hemat',
              folderId: '',
              mcpUploadTool: '',
              convertExcelToSheets: true,
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const GoogleDriveSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Google Drive & MCP'), findsOneWidget);
    expect(find.text('Salin Script MCP'), findsOneWidget);
    expect(find.text('Simpan & Tes Koneksi MCP'), findsOneWidget);
  });

  testWidgets(
      'v1.4.0: SecurityBackupScreen renders custom HH:mm notification time cleanly on 360dp screen',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureKeyStoreProvider.overrideWithValue(_TestKeyStore()),
          activeFamilyProvider.overrideWith((ref) => Stream.value(null)),
          familyMembersProvider.overrideWith((ref) => Stream.value(const [])),
          appLockStatusProvider.overrideWith(
            (ref) async => const AppLockStatus(
              lockEnabled: false,
              biometricEnabled: false,
              biometricAvailable: false,
            ),
          ),
          billNotificationSettingsProvider.overrideWith(
            (ref) async => const BillNotificationSettings(
              enabled: true,
              hour: 6,
              minute: 45,
              exactAlarmAllowed: true,
            ),
          ),
          upcomingBillRemindersProvider.overrideWith((ref) async => const []),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const SecurityBackupScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Jam Notifikasi (Custom)'), findsOneWidget);
    expect(find.text('06:45'), findsOneWidget);
  });

  testWidgets(
      'v1.5.0: TransactionsTab multi-select mode shows Dompet, Tanggal, Hapus cleanly on 360dp screen',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final mockWallet = Wallet(
      id: 'w-1',
      familyId: 'fam-1',
      ownerMemberId: 'm-1',
      name: 'Kas Keluarga',
      type: WalletType.cash,
      visibility: VisibilityScope.shared,
      initialBalance: 1000000,
      icon: 'payments',
      color: 0xFF0E7C66,
      createdAt: nowMs,
      updatedAt: nowMs,
      updatedByDeviceId: 'dev-1',
      isDeleted: false,
    );
    final mockTx = Transaction(
      id: 'tx-1',
      familyId: 'fam-1',
      memberId: 'm-1',
      walletId: 'w-1',
      toWalletId: null,
      categoryId: null,
      type: TransactionType.expense,
      amount: 35000,
      date: nowMs,
      merchant: 'Kopi Susu',
      note: null,
      receiptPath: null,
      receiptHash: null,
      source: TransactionSource.manual,
      visibility: VisibilityScope.shared,
      createdAt: nowMs,
      updatedAt: nowMs,
      updatedByDeviceId: 'dev-1',
      isDeleted: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureKeyStoreProvider.overrideWithValue(_TestKeyStore()),
          activeFamilyProvider.overrideWith((ref) => Stream.value(null)),
          familyMembersProvider.overrideWith((ref) => Stream.value(const [])),
          walletsWithBalanceProvider.overrideWith(
            (ref) => Stream.value([
              WalletWithBalance(wallet: mockWallet, balance: 965000),
            ]),
          ),
          allWalletsWithBalanceProvider.overrideWith(
            (ref) => Stream.value([
              WalletWithBalance(wallet: mockWallet, balance: 965000),
            ]),
          ),
          filteredTransactionsProvider.overrideWith(
            (ref) => Stream.value([
              TransactionWithDetails(transaction: mockTx, wallet: mockWallet),
            ]),
          ),
          archivedTransactionsProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          selectedMonthSummaryProvider.overrideWith(
            (ref) => Stream.value(
              const MonthlyCashflowSummary(
                totalIncome: 0,
                totalExpense: 35000,
                transactionCount: 1,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const TransactionsTab(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Kopi Susu'), findsOneWidget);

    // Tap multi-select button in AppBar
    await tester.tap(find.byTooltip('Pilih Banyak (Edit / Hapus Massal)'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('0 dipilih'), findsOneWidget);
    expect(find.text('Dompet'), findsOneWidget);
    expect(find.text('Tanggal'), findsOneWidget);
    expect(find.text('Hapus'), findsOneWidget);

    // Tap item to select it
    await tester.tap(find.text('Kopi Susu'));
    await tester.pumpAndSettle();
    expect(find.text('1 dipilih'), findsOneWidget);
  });

  testWidgets(
      'v1.5.0: TransactionArchiveScreen shows restorable Aktifkan vs expired Terkunci cleanly on 360dp screen',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final recentDeletedMs =
        now.subtract(const Duration(days: 2)).toUtc().millisecondsSinceEpoch;
    final expiredDeletedMs =
        now.subtract(const Duration(days: 10)).toUtc().millisecondsSinceEpoch;

    final mockWallet = Wallet(
      id: 'w-1',
      familyId: 'fam-1',
      ownerMemberId: 'm-1',
      name: 'Kas Keluarga',
      type: WalletType.cash,
      visibility: VisibilityScope.shared,
      initialBalance: 1000000,
      icon: 'payments',
      color: 0xFF0E7C66,
      createdAt: expiredDeletedMs,
      updatedAt: expiredDeletedMs,
      updatedByDeviceId: 'dev-1',
      isDeleted: false,
    );

    final recentTx = Transaction(
      id: 'tx-recent',
      familyId: 'fam-1',
      memberId: 'm-1',
      walletId: 'w-1',
      toWalletId: null,
      categoryId: null,
      type: TransactionType.expense,
      amount: 45000,
      date: recentDeletedMs,
      merchant: 'Makan Siang',
      note: null,
      receiptPath: null,
      receiptHash: null,
      source: TransactionSource.manual,
      visibility: VisibilityScope.shared,
      createdAt: recentDeletedMs,
      updatedAt: recentDeletedMs,
      updatedByDeviceId: 'dev-1',
      isDeleted: true,
    );

    final expiredTx = Transaction(
      id: 'tx-expired',
      familyId: 'fam-1',
      memberId: 'm-1',
      walletId: 'w-1',
      toWalletId: null,
      categoryId: null,
      type: TransactionType.expense,
      amount: 90000,
      date: expiredDeletedMs,
      merchant: 'Belanja Lama',
      note: null,
      receiptPath: null,
      receiptHash: null,
      source: TransactionSource.manual,
      visibility: VisibilityScope.shared,
      createdAt: expiredDeletedMs,
      updatedAt: expiredDeletedMs,
      updatedByDeviceId: 'dev-1',
      isDeleted: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureKeyStoreProvider.overrideWithValue(_TestKeyStore()),
          archivedTransactionsProvider.overrideWith(
            (ref) => Stream.value([
              TransactionWithDetails(transaction: recentTx, wallet: mockWallet),
              TransactionWithDetails(transaction: expiredTx, wallet: mockWallet),
            ]),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const TransactionArchiveScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Panel Arsip Transaksi'), findsOneWidget);
    expect(find.text('Makan Siang'), findsOneWidget);
    expect(find.text('Belanja Lama'), findsOneWidget);
    expect(find.text('Aktifkan'), findsOneWidget);
    expect(find.text('Terkunci'), findsOneWidget);
  });
}
