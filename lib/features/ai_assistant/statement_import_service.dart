import 'dart:convert';
import 'dart:typed_data';

import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/utils/currency_formatter.dart';
import 'package:si_hemat/features/ai_assistant/ai_finance_service.dart';
import 'package:si_hemat/features/ai_assistant/ai_models.dart';
import 'package:si_hemat/features/ai_assistant/gemini_client.dart';
import 'package:si_hemat/features/ai_assistant/nine_router_client.dart';
import 'package:si_hemat/features/transactions/transaction_service.dart';
import 'package:si_hemat/features/wallets/wallet_service.dart';
import 'package:uuid/uuid.dart';

class StatementImportProgress {
  const StatementImportProgress({
    required this.currentPage,
    required this.totalPages,
    required this.foundCount,
    required this.statusText,
  });

  final int currentPage;
  final int totalPages;
  final int foundCount;
  final String statusText;

  double get fraction => totalPages <= 0 ? 0 : currentPage / totalPages;
}

class StatementDraftItem {
  const StatementDraftItem({
    required this.tempId,
    required this.type,
    required this.amount,
    required this.date,
    required this.merchant,
    this.note,
    this.categoryId,
    this.categoryName,
    this.toWalletId,
    this.toWalletName,
    this.pageNumber = 1,
    required this.fingerprint,
    this.isDuplicate = false,
    this.duplicateReason,
    this.isSelfTransferSuspected = false,
    this.selfTransferHint,
    this.candidateWalletIds = const [],
    this.mergeExistingIncomeId,
    this.mergeExistingWalletName,
    this.selected = true,
  });

  final String tempId;
  final String type; // expense | income | transfer
  final int amount;
  final DateTime date;
  final String merchant;
  final String? note;
  final String? categoryId;
  final String? categoryName;
  final String? toWalletId;
  final String? toWalletName;
  final int pageNumber;
  final String fingerprint;
  final bool isDuplicate;
  final String? duplicateReason;
  final bool isSelfTransferSuspected;
  final String? selfTransferHint;
  final List<String> candidateWalletIds;
  final String? mergeExistingIncomeId;
  final String? mergeExistingWalletName;
  final bool selected;

  StatementDraftItem copyWith({
    String? type,
    int? amount,
    DateTime? date,
    String? merchant,
    String? note,
    String? categoryId,
    String? categoryName,
    String? toWalletId,
    String? toWalletName,
    bool clearToWallet = false,
    String? fingerprint,
    bool? isDuplicate,
    String? duplicateReason,
    bool clearDuplicateReason = false,
    bool? isSelfTransferSuspected,
    String? selfTransferHint,
    bool clearSelfTransferHint = false,
    List<String>? candidateWalletIds,
    String? mergeExistingIncomeId,
    String? mergeExistingWalletName,
    bool clearMergeIncome = false,
    bool? selected,
  }) {
    return StatementDraftItem(
      tempId: tempId,
      type: type ?? this.type,
      amount: amount ?? this.amount,
      date: date ?? this.date,
      merchant: merchant ?? this.merchant,
      note: note ?? this.note,
      categoryId: categoryId ?? this.categoryId,
      categoryName: categoryName ?? this.categoryName,
      toWalletId: clearToWallet ? null : (toWalletId ?? this.toWalletId),
      toWalletName: clearToWallet ? null : (toWalletName ?? this.toWalletName),
      pageNumber: pageNumber,
      fingerprint: fingerprint ?? this.fingerprint,
      isDuplicate: isDuplicate ?? this.isDuplicate,
      duplicateReason: clearDuplicateReason
          ? null
          : (duplicateReason ?? this.duplicateReason),
      isSelfTransferSuspected:
          isSelfTransferSuspected ?? this.isSelfTransferSuspected,
      selfTransferHint: clearSelfTransferHint
          ? null
          : (selfTransferHint ?? this.selfTransferHint),
      candidateWalletIds: candidateWalletIds ?? this.candidateWalletIds,
      mergeExistingIncomeId: clearMergeIncome
          ? null
          : (mergeExistingIncomeId ?? this.mergeExistingIncomeId),
      mergeExistingWalletName: clearMergeIncome
          ? null
          : (mergeExistingWalletName ?? this.mergeExistingWalletName),
      selected: selected ?? this.selected,
    );
  }
}

class StatementImportResult {
  const StatementImportResult({
    required this.items,
    required this.pagesProcessed,
    required this.summaryReply,
    this.detectedBank,
    this.detectedAccountLast4,
    this.detectedAccountHolder,
    this.detectedPeriod,
    this.suggestedWalletId,
    this.partialWarning,
  });

  final List<StatementDraftItem> items;
  final int pagesProcessed;
  final String summaryReply;
  final String? detectedBank;
  final String? detectedAccountLast4;
  final String? detectedAccountHolder;
  final String? detectedPeriod;
  final String? suggestedWalletId;
  final String? partialWarning;

  bool get hasDetectedAccount =>
      (detectedBank != null && detectedBank!.trim().isNotEmpty) ||
      (detectedAccountLast4 != null && detectedAccountLast4!.trim().isNotEmpty);

  String get detectedAccountLabel {
    final bank = detectedBank?.trim() ?? '';
    final last4 = detectedAccountLast4?.trim() ?? '';
    if (bank.isNotEmpty && last4.isNotEmpty) return '$bank ••••$last4';
    if (last4.isNotEmpty) return 'Rekening ••••$last4';
    return bank;
  }
}

/// Parses 1-month PDF bank statements (rendered to page images) and
/// multi-screenshot mobile banking histories into deduplicated batch drafts.
class StatementImportService {
  StatementImportService({
    required this.db,
    required this.aiService,
    required this.transactionService,
    required this.walletService,
  });

  final AppDatabase db;
  final AiFinanceService aiService;
  final TransactionService transactionService;
  final WalletService walletService;
  static const Uuid _uuid = Uuid();

  /// Computes a deterministic fingerprint for deduplication across overlapping
  /// screenshots and existing SQLite records (`Transactions.receiptHash`).
  static String buildFingerprint({
    required String walletId,
    required DateTime date,
    required String type,
    required int amount,
    required String merchant,
  }) {
    final day =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final normMerchant = normalizeMerchant(merchant);
    return 'stmt:$walletId|$day|$type|$amount|$normMerchant';
  }

  static String normalizeMerchant(String raw) {
    final cleaned = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '')
        .trim();
    return cleaned.length > 24 ? cleaned.substring(0, 24) : cleaned;
  }

  /// Parses one or more rendered PDF pages or mobile banking screenshots sequentially,
  /// extracts bank/account metadata (when visible), and runs 2-level deduplication.
  Future<StatementImportResult> parseStatementPages({
    required String familyId,
    required String selectedWalletId,
    required List<Uint8List> pageImages,
    DateTime? now,
    void Function(StatementImportProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (pageImages.isEmpty) {
      throw ArgumentError('Pilih minimal 1 file PDF atau gambar mutasi.');
    }

    final refNow = now ?? DateTime.now();
    final walletsWithBal = await db.getWalletsWithBalance(familyId);
    final wallets = walletsWithBal.map((w) => w.wallet).toList();
    final categories = await db.watchCategories(familyId).first;
    final hints = await walletService.loadBankHints();

    final selectedWallet =
        wallets.where((w) => w.id == selectedWalletId).firstOrNull;
    final otherWalletDescriptions = wallets
        .where((w) => w.id != selectedWalletId)
        .map((w) {
          final h = hints[w.id];
          final extras = <String>[
            if (h != null && h.bankName.isNotEmpty) h.bankName,
            if (h != null && h.last4.isNotEmpty) '••••${h.last4}',
            if (h != null && h.accountHolder.isNotEmpty) 'a.n. ${h.accountHolder}',
          ];
          return extras.isEmpty ? w.name : '${w.name} (${extras.join(', ')})';
        })
        .join('; ');
    final expenseCats = categories
        .where((c) => c.type == CategoryType.expense)
        .map((c) => c.name)
        .join(', ');
    final incomeCats = categories
        .where((c) => c.type == CategoryType.income)
        .map((c) => c.name)
        .join(', ');
    final todayIso =
        '${refNow.year}-${refNow.month.toString().padLeft(2, '0')}-${refNow.day.toString().padLeft(2, '0')}';

    final systemInstruction = '''
Kamu adalah asisten OCR mutasi rekening bank & e-wallet Indonesia untuk aplikasi Si-Hemat.
Hari ini: $todayIso (tahun saat ini: ${refNow.year}).
Dompet sumber yang sedang diimpor: ${selectedWallet?.name ?? 'Rekening Bank'}.
Dompet lain milik pengguna (hanya untuk deteksi Transfer antar dompet sendiri): [$otherWalletDescriptions].
Kategori pengeluaran: [$expenseCats].
Kategori pemasukan: [$incomeCats].

ATURAN SANGAT KETAT (WAJIB DIIKUTI):
1. Ekstrak SEMUA baris mutasi uang nyata yang lengkap pada halaman/gambar ini.
2. NOMINAL RUPIAH BULAT (INTEGER) — WASPADAI DESIMAL SEN:
   - Banyak m-banking & PDF memakai ",00", ".00", atau angka kecil superscript "⁰⁰" di belakang nominal (contoh: "- Rp 50.000⁰⁰" = 50000 BUKAN 5000000; "- Rp 115.600⁰⁰" = 115600; "1,250,000.00" = 1250000; "6.000,00" = 6000).
   - Buang 2 digit sen di belakang koma/desimal/superscript.
3. ABAIKAN BARIS TERPOTONG & TEKS NON-TRANSAKSI:
   - Jika ada baris terpotong di tepi paling atas atau paling bawah screenshot yang TIDAK memiliki nominal lengkap, JANGAN diekstrak.
   - Abaikan poin reward (seperti "+ 1 poin", "Livin'poin"), kolom "Saldo Akhir / Balance / Saldo Awal", ringkasan total mutasi, header tabel, dan footer ("Anda telah mencapai akhir mutasi...").
4. ARAH TRANSAKSI (type):
   - Tanda minus "- Rp", "DB", "Debit", "QR Bayar", "Biaya", pembayaran → "expense".
   - Tanda plus "+ Rp", "CR", "Kredit", gaji, bunga, transfer masuk → "income".
   - Jika transaksi adalah Top-up / Transfer yang JELAS menuju salah satu dompet spesifik di daftar "Dompet lain milik pengguna" (contoh: "Pembayaran OVO" dan ada dompet bernama OVO, atau nama bank tujuan cocok tunggal), set type = "transfer" dan isi to_wallet_name dengan nama dompet yang cocok. Jika tidak pasti dompet tujuan mana (mis. hanya tertera nama orang tanpa nama bank), gunakan "expense" dan WAJIB pertahankan nama lengkap penerima/pengirim pada field merchant/note agar aplikasi bisa mendeteksi indikasi transfer ke dompet sendiri.
5. TANGGAL: Format YYYY-MM-DD. Jika hanya ada tanggal & bulan (mis. "05/11"), gunakan tahun dari header periode mutasi atau ${refNow.year}.
6. METADATA REKENING: Isi detected_bank, detected_account_last4 (4 digit terakhir saja), dan detected_account_holder (nama pemilik rekening pada header mutasi) HANYA JIKA tertulis jelas di halaman/gambar. Jika tidak tampak (mis. screenshot m-banking polos), isi string kosong "". Dilarang mengarang nomor rekening atau nama.
7. MERCHANT & KATEGORI: Bersihkan nama merchant (mis. "Nasi Goreng 76., KLP DUA", "HOLLAND BAKERY BINONG", "Biaya administrasi kartu debit") dan pilih kategori paling relevan dari daftar di atas. Untuk baris transfer antar rekening, pertahankan kata transfer & nama penerima/bank pada merchant/note.
''';

    final schema = <String, dynamic>{
      'type': 'object',
      'properties': {
        'detected_bank': {'type': 'string'},
        'detected_account_last4': {'type': 'string'},
        'detected_account_holder': {'type': 'string'},
        'detected_period': {'type': 'string'},
        'transactions': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'type': {
                'type': 'string',
                'enum': ['expense', 'income', 'transfer'],
              },
              'amount': {'type': 'integer'},
              'date': {'type': 'string', 'description': 'Format YYYY-MM-DD'},
              'merchant': {'type': 'string'},
              'category_name': {'type': 'string'},
              'to_wallet_name': {'type': 'string'},
              'note': {'type': 'string'},
            },
            'required': ['type', 'amount', 'merchant'],
          },
        },
      },
      'required': ['transactions'],
    };

    final collected = <StatementDraftItem>[];
    String? detectedBank;
    String? detectedLast4;
    String? detectedHolder;
    String? detectedPeriod;
    String? partialWarning;
    var processedPages = 0;

    for (var i = 0; i < pageImages.length; i++) {
      if (isCancelled?.call() == true) break;
      final pageNum = i + 1;
      onProgress?.call(
        StatementImportProgress(
          currentPage: pageNum,
          totalPages: pageImages.length,
          foundCount: collected.length,
          statusText:
              'AI sedang membaca halaman/gambar $pageNum dari ${pageImages.length}...',
        ),
      );

      final String rawJson;
      try {
        rawJson = await aiService.runMultimodalPrompt(
          systemInstruction: systemInstruction,
          userText:
              'Baca halaman/screenshot mutasi ke-$pageNum dari ${pageImages.length} ini dan ekstrak seluruh baris transaksi lengkap dalam JSON.',
          imageBytes: pageImages[i],
          imageMimeType: 'image/jpeg',
          jsonSchema: schema,
          maxOutputTokens: 4096,
        );
      } catch (e) {
        if (processedPages == 0) rethrow;
        partialWarning =
            'Proses berhenti pada halaman $pageNum/${pageImages.length}: $e. '
            '${collected.length} transaksi dari $processedPages halaman sebelumnya tetap berhasil diselamatkan.';
        break;
      }

      processedPages++;
      final decoded = _decodePageJson(
        rawJson: rawJson,
        walletId: selectedWalletId,
        wallets: wallets,
        categories: categories,
        fallbackDate: refNow,
        pageNumber: pageNum,
      );

      if ((detectedBank == null || detectedBank.isEmpty) &&
          decoded.detectedBank != null &&
          decoded.detectedBank!.isNotEmpty) {
        detectedBank = decoded.detectedBank;
      }
      if ((detectedLast4 == null || detectedLast4.isEmpty) &&
          decoded.detectedLast4 != null &&
          decoded.detectedLast4!.isNotEmpty) {
        detectedLast4 = decoded.detectedLast4;
      }
      if ((detectedHolder == null || detectedHolder.isEmpty) &&
          decoded.detectedHolder != null &&
          decoded.detectedHolder!.isNotEmpty) {
        detectedHolder = decoded.detectedHolder;
      }
      if ((detectedPeriod == null || detectedPeriod.isEmpty) &&
          decoded.detectedPeriod != null &&
          decoded.detectedPeriod!.isNotEmpty) {
        detectedPeriod = decoded.detectedPeriod;
      }

      collected.addAll(decoded.items);
    }

    final suggestedWalletId = WalletService.findMatchingWalletId(
      wallets: wallets,
      hints: hints,
      detectedBank: detectedBank,
      detectedLast4: detectedLast4,
    );

    final deduped = await applyDeduplication(
      familyId: familyId,
      walletId: selectedWalletId,
      items: collected,
      detectedAccountHolder: detectedHolder,
    );

    final dupCount = deduped.where((e) => e.isDuplicate).length;
    final suspectedCount =
        deduped.where((e) => e.isSelfTransferSuspected).length;
    final mergeCount =
        deduped.where((e) => e.mergeExistingIncomeId != null).length;
    final notes = <String>[
      if (dupCount > 0) '$dupCount duplikat otomatis tidak dicentang',
      if (mergeCount > 0) '$mergeCount transfer cocok & siap digabung anti-dobel',
      if (suspectedCount > 0) '$suspectedCount indikasi transfer ke dompet sendiri',
    ];
    final reply = deduped.isEmpty
        ? 'Tidak ditemukan baris transaksi lengkap pada $processedPages halaman/gambar ini.'
        : 'Berhasil membaca ${deduped.length} transaksi dari $processedPages halaman/gambar${notes.isNotEmpty ? ' (${notes.join('; ')})' : ''}.';

    return StatementImportResult(
      items: deduped,
      pagesProcessed: processedPages,
      summaryReply: reply,
      detectedBank: detectedBank,
      detectedAccountLast4: detectedLast4,
      detectedAccountHolder: detectedHolder,
      detectedPeriod: detectedPeriod,
      suggestedWalletId: suggestedWalletId,
      partialWarning: partialWarning,
    );
  }

  /// Converts drafts from single-receipt scan fallback into batch review items.
  Future<StatementImportResult> fromAiDrafts({
    required String familyId,
    required String walletId,
    required List<AiTransactionDraft> drafts,
  }) async {
    final converted = drafts
        .map(
          (d) => StatementDraftItem(
            tempId: _uuid.v4(),
            type: d.type,
            amount: d.amount,
            date: d.date,
            merchant: (d.merchant != null && d.merchant!.trim().isNotEmpty)
                ? d.merchant!.trim()
                : (d.categoryName ?? 'Transaksi'),
            note: d.note,
            categoryId: d.categoryId,
            categoryName: d.categoryName,
            toWalletId: d.toWalletId,
            toWalletName: d.toWalletName,
            pageNumber: 1,
            fingerprint: buildFingerprint(
              walletId: walletId,
              date: d.date,
              type: d.type,
              amount: d.amount,
              merchant: d.merchant ?? d.categoryName ?? '',
            ),
          ),
        )
        .toList();

    final deduped = await applyDeduplication(
      familyId: familyId,
      walletId: walletId,
      items: converted,
    );

    return StatementImportResult(
      items: deduped,
      pagesProcessed: 1,
      summaryReply:
          '${deduped.length} transaksi siap direview sebelum disimpan.',
    );
  }

  /// Re-evaluates:
  /// 1. Local SQLite duplicates (`receiptHash` + soft day/type/amount) & cross-page overlaps.
  /// 2. Cross-wallet forward transfer deduplication (`Transfer` from another wallet INTO [walletId], ±1 day)
  ///    using a multiset pool so importing statements of 2–3+ wallets never double-counts inflows.
  /// 3. Cross-wallet reverse reconciliation (matching an outgoing transfer/self-transfer against a
  ///    previously imported `income` on another wallet within ±1 day) so uploading destination wallet first
  ///    and source wallet second cleanly merges them into 1 transfer.
  /// 4. Account-holder / owner-name self-transfer detection (auto-transfer on unambiguous match, or
  ///    amber suspicion badge + candidate wallet chips when multiple own wallets share the same owner name).
  ///
  /// Safe to call again whenever the user switches the target wallet dropdown.
  Future<List<StatementDraftItem>> applyDeduplication({
    required String familyId,
    required String walletId,
    required List<StatementDraftItem> items,
    String? detectedAccountHolder,
  }) async {
    if (items.isEmpty) return const [];

    // Compute date range to inspect existing SQLite transactions efficiently
    var minDate = items.first.date;
    var maxDate = items.first.date;
    for (final item in items) {
      if (item.date.isBefore(minDate)) minDate = item.date;
      if (item.date.isAfter(maxDate)) maxDate = item.date;
    }

    final walletsWithBal = await db.getWalletsWithBalance(familyId);
    final wallets = walletsWithBal.map((w) => w.wallet).toList();
    final walletById = {for (final w in wallets) w.id: w};
    final otherWallets = wallets.where((w) => w.id != walletId).toList();
    final members = await db.getFamilyMembers(familyId);
    final memberById = {for (final m in members) m.id: m};
    final hints = await walletService.loadBankHints();

    final existingFamilyTxs = await db.getTransactionsDetailed(familyId);

    final startDay = DateTime(minDate.year, minDate.month, minDate.day - 2);
    final endDay = DateTime(maxDate.year, maxDate.month, maxDate.day + 3);

    // Build occurrence pools of existing DB transactions in range
    final dbHashCounts = <String, int>{};
    final dbKeyCounts = <String, int>{};
    final incomingTransfersByAmount = <int, List<_IncomingTransferSlot>>{};
    final otherWalletIncomesByAmount = <int, List<_OtherIncomeSlot>>{};

    for (final detailed in existingFamilyTxs) {
      final tx = detailed.transaction;
      final localDate =
          DateTime.fromMillisecondsSinceEpoch(tx.date, isUtc: true).toLocal();
      if (localDate.isBefore(startDay) || localDate.isAfter(endDay)) continue;

      if (tx.walletId == walletId) {
        if (tx.receiptHash != null && tx.receiptHash!.isNotEmpty) {
          dbHashCounts[tx.receiptHash!] =
              (dbHashCounts[tx.receiptHash!] ?? 0) + 1;
        }
        final softKey = _softDayAmountKey(localDate, tx.type, tx.amount);
        dbKeyCounts[softKey] = (dbKeyCounts[softKey] ?? 0) + 1;
      } else if (tx.type == TransactionType.transfer &&
          tx.toWalletId == walletId) {
        // Pool 3 (Forward anti-double): Another wallet ALREADY transferred into `walletId`!
        final fromName =
            detailed.wallet?.name ?? walletById[tx.walletId]?.name ?? 'Dompet Lain';
        incomingTransfersByAmount
            .putIfAbsent(tx.amount, () => [])
            .add(
              _IncomingTransferSlot(
                txId: tx.id,
                localDate: localDate,
                fromWalletName: fromName,
              ),
            );
      } else if (tx.type == TransactionType.income && tx.walletId != walletId) {
        // Pool 4 (Reverse reconciliation): Another wallet ALREADY recorded an `income`
        // that may actually be the destination half of an outgoing transfer from `walletId`.
        final targetW = detailed.wallet ?? walletById[tx.walletId];
        if (targetW != null) {
          otherWalletIncomesByAmount
              .putIfAbsent(tx.amount, () => [])
              .add(
                _OtherIncomeSlot(
                  txId: tx.id,
                  localDate: localDate,
                  walletId: targetW.id,
                  walletName: targetW.name,
                ),
              );
        }
      }
    }

    // Track items seen on EARLIER pages to catch scrolling screenshot overlaps
    // without flagging two legitimate identical transactions on the SAME page.
    final seenByPage = <String, int>{};
    final output = <StatementDraftItem>[];

    for (final rawItem in items) {
      // If switching targetWallet made a transfer's toWallet == sourceWallet, revert to expense
      final invalidSelfTransfer = rawItem.type == TransactionType.transfer &&
          rawItem.toWalletId == walletId;
      var effectiveType =
          invalidSelfTransfer ? TransactionType.expense : rawItem.type;
      var effectiveToWalletId =
          invalidSelfTransfer ? null : rawItem.toWalletId;
      var effectiveToWalletName =
          invalidSelfTransfer ? null : rawItem.toWalletName;

      var fp = buildFingerprint(
        walletId: walletId,
        date: rawItem.date,
        type: effectiveType,
        amount: rawItem.amount,
        merchant: rawItem.merchant,
      );
      var softKey = _softDayAmountKey(
        rawItem.date,
        effectiveType,
        rawItem.amount,
      );

      var isDup = false;
      String? reason;
      var isSelfTransferSuspected = false;
      String? selfTransferHint;
      var candidateWalletIds = const <String>[];
      String? mergeExistingIncomeId;
      String? mergeExistingWalletName;

      // 1. Exact receiptHash match in DB (same primary wallet)
      if ((dbHashCounts[fp] ?? 0) > 0) {
        dbHashCounts[fp] = dbHashCounts[fp]! - 1;
        if ((dbKeyCounts[softKey] ?? 0) > 0) {
          dbKeyCounts[softKey] = dbKeyCounts[softKey]! - 1;
        }
        isDup = true;
        reason = 'Sudah pernah diimpor ke dompet ini';
      }
      // 2. Soft DB match (same primary wallet + calendar day + type + exact amount)
      else if ((dbKeyCounts[softKey] ?? 0) > 0) {
        dbKeyCounts[softKey] = dbKeyCounts[softKey]! - 1;
        isDup = true;
        reason = 'Kemungkinan sudah tercatat di buku keuangan';
      }
      // 3. Cross-wallet forward anti-double:
      // Draft `income` on `walletId` matches an existing `Transfer` from another wallet -> `walletId` (±1 day)
      else if (effectiveType == TransactionType.income) {
        final matchedSlot = _consumeClosestIncomingTransfer(
          incomingTransfersByAmount[rawItem.amount],
          rawItem.date,
        );
        if (matchedSlot != null) {
          isDup = true;
          reason =
              'Sudah tercatat via Transfer masuk dari ${matchedSlot.fromWalletName} (${_formatDayMonthYear(matchedSlot.localDate)})';
        }
      }

      // 4. Cross-page screenshot overlap (same fingerprint seen on an earlier page)
      if (!isDup &&
          seenByPage.containsKey(fp) &&
          seenByPage[fp]! < rawItem.pageNumber) {
        isDup = true;
        reason = 'Overlap dengan gambar/halaman sebelumnya';
      }
      // Always record earliest page seen so overlapping copies on later pages
      // are caught even when earlier pages already matched DB records.
      seenByPage.putIfAbsent(fp, () => rawItem.pageNumber);

      // 5. Outgoing items (not duplicates): Reverse cross-wallet reconciliation + Owner-name self-transfer detection
      if (!isDup &&
          otherWallets.isNotEmpty &&
          (effectiveType == TransactionType.transfer ||
              effectiveType == TransactionType.expense)) {
        final ownerMatch = _detectOwnerSelfTransfer(
          item: rawItem,
          sourceWalletId: walletId,
          otherWallets: otherWallets,
          hints: hints,
          memberById: memberById,
          detectedAccountHolder: detectedAccountHolder,
        );

        final incomeSlots = otherWalletIncomesByAmount[rawItem.amount];

        if (effectiveType == TransactionType.transfer &&
            effectiveToWalletId != null) {
          // Reverse reconciliation for already-detected Transfer: check if destination wallet
          // previously imported the incoming credit as `income` within ±1 day.
          final matchedIncome = _consumeClosestOtherIncome(
            incomeSlots,
            rawItem.date,
            preferredWalletIds: {effectiveToWalletId},
            strictPreferredOnly: true,
          );
          if (matchedIncome != null) {
            mergeExistingIncomeId = matchedIncome.txId;
            mergeExistingWalletName = matchedIncome.walletName;
          }
        } else if (effectiveType == TransactionType.expense) {
          final transferSignal =
              _looksLikeTransferText(rawItem) || ownerMatch.hasMatch;

          // 5A. Try reverse reconciliation against existing `income` on another wallet (±1 day)
          // ONLY when there is a transfer or owner-name signal so unrelated expenses never merge!
          if (transferSignal && incomeSlots != null && incomeSlots.isNotEmpty) {
            final preferredIds = ownerMatch.candidateWalletIds.toSet();
            final matchedIncome = _consumeClosestOtherIncome(
              incomeSlots,
              rawItem.date,
              preferredWalletIds: preferredIds,
              strictPreferredOnly: false,
              requireUniqueWallet: true,
            );
            if (matchedIncome != null) {
              effectiveType = TransactionType.transfer;
              effectiveToWalletId = matchedIncome.walletId;
              effectiveToWalletName = matchedIncome.walletName;
              mergeExistingIncomeId = matchedIncome.txId;
              mergeExistingWalletName = matchedIncome.walletName;
            }
          }

          // 5B. If still an `expense`, apply Case 2 owner-name self-transfer matching
          if (effectiveType == TransactionType.expense && ownerMatch.hasMatch) {
            if (ownerMatch.confidentWallet != null) {
              effectiveType = TransactionType.transfer;
              effectiveToWalletId = ownerMatch.confidentWallet!.id;
              effectiveToWalletName = ownerMatch.confidentWallet!.name;
            } else if (ownerMatch.candidateWalletIds.isNotEmpty) {
              isSelfTransferSuspected = true;
              candidateWalletIds = ownerMatch.candidateWalletIds;
              selfTransferHint = ownerMatch.hintText;
            }
          }
        }

        // Recompute fingerprint if type changed (expense -> transfer)
        if (effectiveType != rawItem.type) {
          fp = buildFingerprint(
            walletId: walletId,
            date: rawItem.date,
            type: effectiveType,
            amount: rawItem.amount,
            merchant: rawItem.merchant,
          );
          // Check if the promoted transfer ALREADY exists in DB (e.g. re-uploading Wallet 1)
          softKey = _softDayAmountKey(
            rawItem.date,
            effectiveType,
            rawItem.amount,
          );
          if ((dbHashCounts[fp] ?? 0) > 0) {
            dbHashCounts[fp] = dbHashCounts[fp]! - 1;
            isDup = true;
            reason = 'Sudah pernah diimpor ke dompet ini';
          } else if ((dbKeyCounts[softKey] ?? 0) > 0) {
            dbKeyCounts[softKey] = dbKeyCounts[softKey]! - 1;
            isDup = true;
            reason = 'Kemungkinan sudah tercatat di buku keuangan';
          }
        }
      }

      output.add(
        rawItem.copyWith(
          type: effectiveType,
          toWalletId: effectiveToWalletId,
          toWalletName: effectiveToWalletName,
          clearToWallet: effectiveType != TransactionType.transfer,
          fingerprint: fp,
          isDuplicate: isDup,
          duplicateReason: reason,
          clearDuplicateReason: !isDup,
          isSelfTransferSuspected: isDup ? false : isSelfTransferSuspected,
          selfTransferHint: isDup ? null : selfTransferHint,
          clearSelfTransferHint: isDup || !isSelfTransferSuspected,
          candidateWalletIds: isDup ? const [] : candidateWalletIds,
          mergeExistingIncomeId: isDup ? null : mergeExistingIncomeId,
          mergeExistingWalletName: isDup ? null : mergeExistingWalletName,
          clearMergeIncome: isDup || mergeExistingIncomeId == null,
          selected: !isDup,
        ),
      );
    }

    return output;
  }

  /// Checks if a manually chosen destination wallet [toWalletId] has a matching
  /// previously-imported `income` within ±1 day that should be merged atomically on save.
  Future<({String txId, String walletName})?> findMergeableIncomeForTransfer({
    required String familyId,
    required String toWalletId,
    required DateTime date,
    required int amount,
  }) async {
    final existing = await db.getTransactionsDetailed(
      familyId,
      walletIdFilter: toWalletId,
      typeFilter: TransactionType.income,
    );
    _OtherIncomeSlot? best;
    var bestDiff = 999;
    for (final d in existing) {
      final tx = d.transaction;
      if (tx.walletId != toWalletId || tx.amount != amount) continue;
      final localDate =
          DateTime.fromMillisecondsSinceEpoch(tx.date, isUtc: true).toLocal();
      final diff = _calendarDayDiff(date, localDate);
      if (diff <= 1 && diff < bestDiff) {
        bestDiff = diff;
        best = _OtherIncomeSlot(
          txId: tx.id,
          localDate: localDate,
          walletId: toWalletId,
          walletName: d.wallet?.name ?? 'Dompet Tujuan',
        );
      }
    }
    if (best == null) return null;
    return (txId: best.txId, walletName: best.walletName);
  }

  /// Batch-commits all selected [items] into SQLite, atomically reconciling any
  /// reverse-order cross-wallet transfers (archiving temporary destination incomes
  /// before inserting the Transfer), and optionally remembers bank/last4/holder hints.
  Future<int> commitSelectedItems({
    required String familyId,
    required Wallet targetWallet,
    required List<Wallet> allWallets,
    required List<Category> allCategories,
    required List<StatementDraftItem> items,
    bool rememberAccountHint = false,
    String? detectedBank,
    String? detectedAccountLast4,
    String? detectedAccountHolder,
  }) async {
    final chosen = items.where((i) => i.selected && i.amount > 0).toList();
    if (chosen.isEmpty) {
      throw ArgumentError('Pilih minimal 1 transaksi untuk disimpan.');
    }

    final walletMap = {for (final w in allWallets) w.id: w};
    var savedCount = 0;

    for (final item in chosen) {
      Wallet? toWallet;
      var effectiveType = item.type;
      String? effectiveCategoryId = item.categoryId;

      if (effectiveType == TransactionType.transfer) {
        toWallet =
            item.toWalletId != null ? walletMap[item.toWalletId!] : null;
        if (toWallet == null || toWallet.id == targetWallet.id) {
          effectiveType = TransactionType.expense;
          toWallet = null;
        }
      }

      if (effectiveType != TransactionType.transfer &&
          (effectiveCategoryId == null || effectiveCategoryId.isEmpty)) {
        final fallbackCat = AiEntityMatcher.matchCategory(
          suggestedName: item.categoryName ?? item.merchant,
          txType: effectiveType,
          categories: allCategories,
        );
        effectiveCategoryId = fallbackCat?.id;
      }

      // Case 3 reverse reconciliation: archive the previously-imported temporary
      // `income` on the destination wallet before recording the single Transfer.
      if (effectiveType == TransactionType.transfer &&
          item.mergeExistingIncomeId != null &&
          item.mergeExistingIncomeId!.isNotEmpty) {
        await transactionService.deleteTransaction(item.mergeExistingIncomeId!);
      }

      final fp = buildFingerprint(
        walletId: targetWallet.id,
        date: item.date,
        type: effectiveType,
        amount: item.amount,
        merchant: item.merchant,
      );

      await transactionService.createTransaction(
        familyId: familyId,
        sourceWallet: targetWallet,
        targetWallet: toWallet,
        categoryId: effectiveCategoryId,
        type: effectiveType,
        amount: item.amount,
        date: item.date,
        merchant: item.merchant,
        note: item.note,
        receiptHash: fp,
        source: TransactionSource.aiStatement,
      );
      savedCount++;
    }

    final hasBankOrLast4 = (detectedBank != null && detectedBank.trim().isNotEmpty) ||
        (detectedAccountLast4 != null && detectedAccountLast4.trim().isNotEmpty);
    final hasHolder =
        detectedAccountHolder != null && detectedAccountHolder.trim().isNotEmpty;

    if (rememberAccountHint && (hasBankOrLast4 || hasHolder)) {
      await walletService.setBankHint(
        walletId: targetWallet.id,
        bankName: (detectedBank != null && detectedBank.trim().isNotEmpty)
            ? detectedBank
            : null,
        last4: (detectedAccountLast4 != null &&
                detectedAccountLast4.trim().isNotEmpty)
            ? detectedAccountLast4
            : null,
        accountHolder: hasHolder ? detectedAccountHolder : null,
        preserveExistingIfNull: true,
      );
    } else if (hasHolder && targetWallet.type != WalletType.cash) {
      // Automatically learn account holder name on this wallet if not yet set
      final hints = await walletService.loadBankHints();
      final existing = hints[targetWallet.id];
      if (existing == null || existing.accountHolder.trim().isEmpty) {
        await walletService.setBankHint(
          walletId: targetWallet.id,
          accountHolder: detectedAccountHolder,
          preserveExistingIfNull: true,
        );
      }
    }

    return savedCount;
  }

  static int _calendarDayDiff(DateTime a, DateTime b) {
    final da = DateTime(a.year, a.month, a.day);
    final db = DateTime(b.year, b.month, b.day);
    return da.difference(db).inDays.abs();
  }

  static String _formatDayMonthYear(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  _IncomingTransferSlot? _consumeClosestIncomingTransfer(
    List<_IncomingTransferSlot>? slots,
    DateTime draftDate,
  ) {
    if (slots == null || slots.isEmpty) return null;
    _IncomingTransferSlot? best;
    var bestDiff = 999;
    for (final slot in slots) {
      if (slot.used) continue;
      final diff = _calendarDayDiff(draftDate, slot.localDate);
      if (diff <= 1 && diff < bestDiff) {
        bestDiff = diff;
        best = slot;
      }
    }
    if (best != null) best.used = true;
    return best;
  }

  _OtherIncomeSlot? _consumeClosestOtherIncome(
    List<_OtherIncomeSlot>? slots,
    DateTime draftDate, {
    required Set<String> preferredWalletIds,
    required bool strictPreferredOnly,
    bool requireUniqueWallet = false,
  }) {
    if (slots == null || slots.isEmpty) return null;
    final eligible = <_OtherIncomeSlot>[];
    for (final s in slots) {
      if (s.used) continue;
      if (_calendarDayDiff(draftDate, s.localDate) <= 1) {
        eligible.add(s);
      }
    }
    if (eligible.isEmpty) return null;

    var pool = eligible;
    if (preferredWalletIds.isNotEmpty) {
      final preferred =
          eligible.where((s) => preferredWalletIds.contains(s.walletId)).toList();
      if (preferred.isNotEmpty) {
        pool = preferred;
      } else if (strictPreferredOnly) {
        return null;
      }
    } else if (strictPreferredOnly) {
      return null;
    }

    if (requireUniqueWallet) {
      final distinctWallets = pool.map((s) => s.walletId).toSet();
      if (distinctWallets.length != 1) return null;
    }

    pool.sort(
      (a, b) => _calendarDayDiff(draftDate, a.localDate)
          .compareTo(_calendarDayDiff(draftDate, b.localDate)),
    );
    final chosen = pool.first;
    chosen.used = true;
    return chosen;
  }

  static final RegExp _transferKeywordRegex = RegExp(
    r'\b(trsf|transfer|trf|bifast|bi-fast|skn|rtgs|llg|overbooking|pindah\s*buku|switching|antar\s*bank|kirim\s*uang|top\s*up|topup|top-up|setor|flip|ke\s*rek)\b',
    caseSensitive: false,
  );

  bool _looksLikeTransferText(StatementDraftItem item) {
    final text = '${item.merchant} ${item.note ?? ''}';
    return _transferKeywordRegex.hasMatch(text);
  }

  bool _walletBankMatchesText(
    Wallet wallet,
    WalletBankHint? hint,
    String text,
  ) {
    final textNorm = WalletBankHint.normalizeBank(text);
    if (textNorm.isEmpty) return false;
    final hBank =
        hint != null ? WalletBankHint.normalizeBank(hint.bankName) : '';
    if (hBank.length >= 3 && textNorm.contains(hBank)) return true;
    final last4 = hint?.last4 ?? '';
    if (last4.length == 4 && text.contains(last4)) return true;

    // Check bank-like words inside wallet name (e.g. "(Permata) Keluarga" -> "permata")
    final knownBanks = <String>[
      'bca',
      'mandiri',
      'bni',
      'bri',
      'permata',
      'cimb',
      'niaga',
      'danamon',
      'bsi',
      'btn',
      'ocbc',
      'panin',
      'mega',
      'maybank',
      'jago',
      'seabank',
      'blu',
      'jenius',
      'neobank',
      'allo',
      'gopay',
      'ovo',
      'dana',
      'shopeepay',
      'linkaja',
    ];
    final wLower = wallet.name.toLowerCase();
    final tLower = text.toLowerCase();
    for (final bank in knownBanks) {
      if (RegExp('\\b$bank\\b').hasMatch(wLower) &&
          RegExp('\\b$bank\\b').hasMatch(tLower)) {
        return true;
      }
    }
    return false;
  }

  _OwnerSelfTransferMatch _detectOwnerSelfTransfer({
    required StatementDraftItem item,
    required String sourceWalletId,
    required List<Wallet> otherWallets,
    required Map<String, WalletBankHint> hints,
    required Map<String, Member> memberById,
    String? detectedAccountHolder,
  }) {
    final text = '${item.merchant} ${item.note ?? ''}'.trim();
    if (text.isEmpty || otherWallets.isEmpty) {
      return const _OwnerSelfTransferMatch.none();
    }

    final isTransferLike = _looksLikeTransferText(item);
    final nonCashOthers =
        otherWallets.where((w) => w.type != WalletType.cash).toList();
    final defaultCandidates =
        nonCashOthers.isNotEmpty ? nonCashOthers : otherWallets;

    // 1. Check explicit WalletBankHint.accountHolder across other wallets
    final explicitMatches = <Wallet>[];
    String? matchedLabel;
    for (final w in otherWallets) {
      final holder = hints[w.id]?.accountHolder.trim() ?? '';
      if (holder.isEmpty) continue;
      if (WalletBankHint.holderMatchesText(holder, text)) {
        explicitMatches.add(w);
        matchedLabel ??= holder;
      }
    }

    // 2. Check source wallet's own account holder or PDF header's detectedAccountHolder
    final sourceHolder = hints[sourceWalletId]?.accountHolder.trim() ?? '';
    final selfHolders = <String>[
      if (detectedAccountHolder != null &&
          detectedAccountHolder.trim().isNotEmpty)
        detectedAccountHolder.trim(),
      if (sourceHolder.isNotEmpty) sourceHolder,
    ];
    String? matchedSelfHolder;
    for (final h in selfHolders) {
      if (WalletBankHint.holderMatchesText(h, text)) {
        matchedSelfHolder = h;
        break;
      }
    }

    // 3. Check family member names (only when transaction looks like a transfer)
    final memberMatchedWallets = <Wallet>[];
    String? matchedMemberName;
    if (isTransferLike) {
      for (final m in memberById.values) {
        if (WalletBankHint.holderMatchesText(m.name, text)) {
          matchedMemberName ??= m.name;
          for (final w in defaultCandidates) {
            if (w.ownerMemberId == m.id && !memberMatchedWallets.contains(w)) {
              memberMatchedWallets.add(w);
            }
          }
        }
      }
    }

    // Case A: Explicit wallet holder matched
    if (explicitMatches.isNotEmpty) {
      // Narrow down if bank name or last4 also appears in text
      final bankDisambiguated = explicitMatches
          .where((w) => _walletBankMatchesText(w, hints[w.id], text))
          .toList();
      if (bankDisambiguated.length == 1) {
        return _OwnerSelfTransferMatch.confident(bankDisambiguated.first);
      }

      // Auto-promote ONLY if unambiguous:
      // - exactly 1 wallet matched AND (either it's the only other non-cash wallet,
      //   OR its holder is NOT also the source wallet's holder with other unhinted bank wallets!)
      final otherUnhintedBankWallets = defaultCandidates
          .where(
            (w) =>
                !explicitMatches.any((m) => m.id == w.id) &&
                (hints[w.id]?.accountHolder.trim().isEmpty ?? true),
          )
          .toList();

      if (explicitMatches.length == 1 &&
          (matchedSelfHolder == null || otherUnhintedBankWallets.isEmpty)) {
        return _OwnerSelfTransferMatch.confident(explicitMatches.first);
      }

      // Ambiguous (>1 own wallet possible): flag clearly with candidate chips!
      final candidates = <Wallet>[
        ...explicitMatches,
        if (matchedSelfHolder != null) ...otherUnhintedBankWallets,
      ];
      return _OwnerSelfTransferMatch.suspected(
        candidateWalletIds: candidates.map((w) => w.id).toList(),
        hintText:
            'Indikasi transfer ke dompet sendiri ($matchedLabel) — pilih dompet tujuan',
      );
    }

    // Case B: Matches source statement's own account holder name (zero setup required!)
    if (matchedSelfHolder != null) {
      // Check if a specific bank name inside `text` pinpoints 1 destination wallet
      final bankMatched = defaultCandidates
          .where((w) => _walletBankMatchesText(w, hints[w.id], text))
          .toList();
      if (bankMatched.length == 1) {
        return _OwnerSelfTransferMatch.confident(bankMatched.first);
      }

      // Filter out wallets explicitly hinted to a DIFFERENT person
      final plausible = defaultCandidates.where((w) {
        final h = hints[w.id]?.accountHolder.trim() ?? '';
        if (h.isEmpty) return true;
        return WalletBankHint.holderMatchesText(h, matchedSelfHolder!);
      }).toList();
      final finalCandidates = plausible.isNotEmpty ? plausible : defaultCandidates;

      // Require transfer keyword OR multi-word holder name to avoid false positives
      final isMultiWordHolder =
          WalletBankHint.significantHolderTokens(matchedSelfHolder).length >= 2;
      if (isTransferLike || isMultiWordHolder) {
        return _OwnerSelfTransferMatch.suspected(
          candidateWalletIds: finalCandidates.map((w) => w.id).toList(),
          hintText:
              'Indikasi transfer ke dompet sendiri ($matchedSelfHolder) — pilih dompet tujuan',
        );
      }
    }

    // Case C: Matches a family member's name on a transfer row
    if (matchedMemberName != null) {
      final candidates = memberMatchedWallets.isNotEmpty
          ? memberMatchedWallets
          : defaultCandidates;
      return _OwnerSelfTransferMatch.suspected(
        candidateWalletIds: candidates.map((w) => w.id).toList(),
        hintText:
            'Indikasi transfer ke dompet keluarga/sendiri ($matchedMemberName) — pilih dompet tujuan',
      );
    }

    return const _OwnerSelfTransferMatch.none();
  }

  String _softDayAmountKey(DateTime date, String type, int amount) {
    final day =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    return '$day|$type|$amount';
  }

  ({
    List<StatementDraftItem> items,
    String? detectedBank,
    String? detectedLast4,
    String? detectedHolder,
    String? detectedPeriod,
  }) _decodePageJson({
    required String rawJson,
    required String walletId,
    required List<Wallet> wallets,
    required List<Category> categories,
    required DateTime fallbackDate,
    required int pageNumber,
  }) {
    final cleaned = _stripCodeFence(rawJson);
    final dynamic parsed;
    try {
      parsed = jsonDecode(cleaned);
    } catch (_) {
      throw GeminiException(
        'Respons AI pada halaman $pageNumber tidak berformat JSON valid. Coba ulangi atau gunakan model vision lain.',
      );
    }
    if (parsed is! Map<String, dynamic>) {
      throw GeminiException(
        'Struktur jawaban AI pada halaman $pageNumber tidak sesuai.',
      );
    }

    final bank = (parsed['detected_bank'] as String?)?.trim();
    final last4Raw = (parsed['detected_account_last4'] as String?)?.trim();
    final last4 =
        last4Raw != null ? WalletBankHint.normalizeLast4(last4Raw) : '';
    final holder = (parsed['detected_account_holder'] as String?)?.trim();
    final period = (parsed['detected_period'] as String?)?.trim();

    final rawList = parsed['transactions'];
    final items = <StatementDraftItem>[];

    if (rawList is List) {
      for (final entry in rawList) {
        if (entry is! Map) continue;
        final rawType = entry['type']?.toString() ?? TransactionType.expense;
        var type = (rawType == TransactionType.income ||
                rawType == TransactionType.transfer)
            ? rawType
            : TransactionType.expense;

        final rawAmt = entry['amount'];
        final amount = _parseStatementAmount(rawAmt);
        if (amount <= 0) continue;

        final merchantRaw = entry['merchant']?.toString().trim() ?? '';
        final noteRaw = entry['note']?.toString().trim();
        final merchant = merchantRaw.isNotEmpty
            ? merchantRaw
            : (noteRaw != null && noteRaw.isNotEmpty ? noteRaw : 'Mutasi');

        Wallet? matchedToWallet;
        if (type == TransactionType.transfer) {
          final suggestedTo = entry['to_wallet_name']?.toString().trim();
          if (suggestedTo != null && suggestedTo.isNotEmpty) {
            matchedToWallet = _matchExplicitTargetWallet(
              suggestedName: suggestedTo,
              wallets: wallets,
              excludeWalletId: walletId,
            );
          }
          if (matchedToWallet == null) {
            // Do not guess an unrelated target wallet for transfers; fall back safely to expense.
            type = TransactionType.expense;
          }
        }

        final matchedCat = type == TransactionType.transfer
            ? null
            : AiEntityMatcher.matchCategory(
                suggestedName: entry['category_name']?.toString(),
                txType: type,
                categories: categories,
              );

        final txDate = AiEntityMatcher.parseIsoDateOrFallback(
          entry['date']?.toString(),
          fallbackDate,
        );

        final fp = buildFingerprint(
          walletId: walletId,
          date: txDate,
          type: type,
          amount: amount,
          merchant: merchant,
        );

        items.add(
          StatementDraftItem(
            tempId: _uuid.v4(),
            type: type,
            amount: amount,
            date: txDate,
            merchant: merchant,
            note: (noteRaw != null && noteRaw.isNotEmpty) ? noteRaw : null,
            categoryId: matchedCat?.id,
            categoryName: matchedCat?.name,
            toWalletId: matchedToWallet?.id,
            toWalletName: matchedToWallet?.name,
            pageNumber: pageNumber,
            fingerprint: fp,
          ),
        );
      }
    }

    return (
      items: items,
      detectedBank: (bank != null && bank.isNotEmpty) ? bank : null,
      detectedLast4: last4.isNotEmpty ? last4 : null,
      detectedHolder: (holder != null && holder.isNotEmpty) ? holder : null,
      detectedPeriod: (period != null && period.isNotEmpty) ? period : null,
    );
  }

  /// Parses Rupiah integers safely even if an LLM returns a string with decimal cents
  /// like `"50.000,00"`, `"115600.00"`, or `"- Rp 30.000"`.
  static int parseStatementAmount(dynamic raw) => _parseStatementAmount(raw);

  static int _parseStatementAmount(dynamic raw) {
    if (raw is int) return raw.abs();
    if (raw is num) return raw.round().abs();
    var text = raw?.toString().trim() ?? '';
    if (text.isEmpty) return 0;
    // Strip superscript zeros like ⁰⁰ or trailing ,00 / .00 decimal cents
    text = text.replaceAll(RegExp(r'[⁰¹²³⁴⁵⁶⁷⁸⁹]+$'), '');
    text = text.replaceAll(RegExp(r'[,\.]\d{2}$'), '');
    return (CurrencyFormatter.parseIdr(text) ?? 0).abs();
  }

  Wallet? _matchExplicitTargetWallet({
    required String suggestedName,
    required List<Wallet> wallets,
    required String excludeWalletId,
  }) {
    final needle = suggestedName.trim().toLowerCase();
    if (needle.isEmpty) return null;
    final pool = wallets.where((w) => w.id != excludeWalletId).toList();
    final exact = pool.where((w) => w.name.toLowerCase() == needle).firstOrNull;
    if (exact != null) return exact;
    return pool
        .where(
          (w) =>
              w.name.toLowerCase().contains(needle) ||
              needle.contains(w.name.toLowerCase()),
        )
        .firstOrNull;
  }

  String _stripCodeFence(String raw) {
    var trimmed = NineRouterClient.stripThinkBlocks(raw).trim();
    if (trimmed.startsWith('```')) {
      final lines = trimmed.split('\n');
      if (lines.length >= 3 && lines.last.trim().startsWith('```')) {
        trimmed = lines.sublist(1, lines.length - 1).join('\n').trim();
      }
    }
    final start = trimmed.indexOf('{');
    final end = trimmed.lastIndexOf('}');
    if (start > 0 && end > start) {
      trimmed = trimmed.substring(start, end + 1);
    }
    return trimmed;
  }
}

class _IncomingTransferSlot {
  _IncomingTransferSlot({
    required this.txId,
    required this.localDate,
    required this.fromWalletName,
  });

  final String txId;
  final DateTime localDate;
  final String fromWalletName;
  bool used = false;
}

class _OtherIncomeSlot {
  _OtherIncomeSlot({
    required this.txId,
    required this.localDate,
    required this.walletId,
    required this.walletName,
  });

  final String txId;
  final DateTime localDate;
  final String walletId;
  final String walletName;
  bool used = false;
}

class _OwnerSelfTransferMatch {
  const _OwnerSelfTransferMatch._({
    this.confidentWallet,
    this.candidateWalletIds = const [],
    this.hintText,
  });

  const _OwnerSelfTransferMatch.none() : this._();

  const _OwnerSelfTransferMatch.confident(Wallet wallet)
      : this._(confidentWallet: wallet);

  const _OwnerSelfTransferMatch.suspected({
    required List<String> candidateWalletIds,
    required String hintText,
  }) : this._(
          candidateWalletIds: candidateWalletIds,
          hintText: hintText,
        );

  final Wallet? confidentWallet;
  final List<String> candidateWalletIds;
  final String? hintText;

  bool get hasMatch =>
      confidentWallet != null || candidateWalletIds.isNotEmpty;
}
