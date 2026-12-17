import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/utils/date_formatter.dart';

/// Pure-Dart OOXML (`.xlsx`) workbook generator for Si-Hemat monthly financial
/// and cash-flow analysis reports. Compatible with Microsoft Excel, LibreOffice,
/// Apple Numbers, and Google Sheets (including Google Drive auto-conversion).
class ExcelReportBuilder {
  const ExcelReportBuilder._();

  // Cell style indices matching xl/styles.xml below
  static const int _sTitle = 1;
  static const int _sSection = 2;
  static const int _sHeader = 3;
  static const int _sDataText = 4;
  static const int _sDataIdr = 5;
  static const int _sDataPct = 6;
  static const int _sTotalText = 7;
  static const int _sTotalIdr = 8;
  static const int _sWrap = 9;

  /// Generates a 3-sheet styled `.xlsx` workbook:
  /// 1. `Ringkasan Cash Flow` (KPIs, Category breakdown, 6-month trend, Wallets, optional AI analysis)
  /// 2. `Rincian Transaksi` (full ledger with numeric cash-in/cash-out/transfer columns + live `SUM()` row)
  /// 3. `Anggaran & Tagihan` (budget progress + recurring bill payment status)
  static Uint8List buildMonthlyWorkbook({
    required String familyName,
    required MonthlyReportData report,
    required List<TransactionWithDetails> transactions,
    List<WalletWithBalance> wallets = const [],
    List<BudgetProgressItem> budgets = const [],
    List<RecurringBillWithDetails> bills = const [],
    String scopeLabel = 'Semua (Keluarga + Pribadi)',
    String? aiAnalysisText,
    DateTime? generatedAt,
  }) {
    final sheet1Xml = _buildSummarySheetXml(
      familyName: familyName,
      report: report,
      wallets: wallets,
      scopeLabel: scopeLabel,
      aiAnalysisText: aiAnalysisText,
      generatedAt: generatedAt ?? DateTime.now(),
    );
    final sheet2Xml = _buildTransactionsSheetXml(transactions);
    final sheet3Xml = _buildBudgetsBillsSheetXml(
      budgets: budgets,
      bills: bills,
      month: report.month,
    );

    final archive = Archive();
    void addXml(String path, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    addXml('[Content_Types].xml', _contentTypesXml);
    addXml('_rels/.rels', _rootRelsXml);
    addXml('xl/workbook.xml', _workbookXml);
    addXml('xl/_rels/workbook.xml.rels', _workbookRelsXml);
    addXml('xl/styles.xml', _stylesXml);
    addXml('xl/worksheets/sheet1.xml', sheet1Xml);
    addXml('xl/worksheets/sheet2.xml', sheet2Xml);
    addXml('xl/worksheets/sheet3.xml', sheet3Xml);

    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  // ---------------------------------------------------------------------------
  // Sheet 1: Ringkasan Cash Flow
  // ---------------------------------------------------------------------------

  static String _buildSummarySheetXml({
    required String familyName,
    required MonthlyReportData report,
    required List<WalletWithBalance> wallets,
    required String scopeLabel,
    required String? aiAnalysisText,
    required DateTime generatedAt,
  }) {
    final rows = StringBuffer();
    var r = 1;

    void textRow(List<(String, int)> cells, {double? height}) {
      rows.write(_rowXml(r, [
        for (var i = 0; i < cells.length; i++)
          _strCell(_colLetter(i + 1), r, cells[i].$1, cells[i].$2),
      ], height: height));
      r++;
    }

    final monthTitle = DateFormatter.formatMonthYear(report.month);
    final printedAt = DateFormat('dd MMM yyyy HH:mm', 'id_ID').format(generatedAt);
    final totalWalletBalance = wallets.fold<int>(0, (s, w) => s + w.balance);

    textRow([('SI-HEMAT — LAPORAN & ANALISA CASH FLOW', _sTitle)], height: 24);
    textRow([('Buku Keuangan', _sTotalText), (familyName, _sDataText)]);
    textRow([('Periode Laporan', _sTotalText), (monthTitle, _sDataText)]);
    textRow([('Ruang Lingkup', _sTotalText), (scopeLabel, _sDataText)]);
    textRow([('Tanggal Dibuat', _sTotalText), (printedAt, _sDataText)]);
    r++; // blank row

    // KPI Cash Flow Section
    textRow([('RINGKASAN ARUS KAS (CASH FLOW)', _sSection)]);
    textRow([('Indikator', _sHeader), ('Nilai', _sHeader)]);

    rows.write(_rowXml(r, [
      _strCell('A', r, 'Total Pemasukan', _sDataText),
      _numCell('B', r, report.summary.totalIncome, _sDataIdr),
    ]));
    r++;
    rows.write(_rowXml(r, [
      _strCell('A', r, 'Total Pengeluaran', _sDataText),
      _numCell('B', r, report.summary.totalExpense, _sDataIdr),
    ]));
    r++;
    rows.write(_rowXml(r, [
      _strCell('A', r, 'Selisih / Tabungan Bersih', _sTotalText),
      _formulaCell(
        'B',
        r,
        'B${r - 2}-B${r - 1}',
        report.summary.netCashflow,
        _sTotalIdr,
      ),
    ]));
    r++;
    rows.write(_rowXml(r, [
      _strCell('A', r, 'Saving Rate', _sDataText),
      _numCell('B', r, report.summary.savingRatePercent / 100.0, _sDataPct),
    ]));
    r++;
    rows.write(_rowXml(r, [
      _strCell('A', r, 'Jumlah Transaksi Bulan Ini', _sDataText),
      _numCell('B', r, report.summary.transactionCount, _sDataText),
    ]));
    r++;
    if (wallets.isNotEmpty) {
      rows.write(_rowXml(r, [
        _strCell('A', r, 'Total Saldo Seluruh Dompet', _sTotalText),
        _numCell('B', r, totalWalletBalance, _sTotalIdr),
      ]));
      r++;
    }
    r++;

    // Expense by Category Table
    textRow([('PENGELUARAN PER KATEGORI', _sSection)]);
    textRow([
      ('Kategori', _sHeader),
      ('Jumlah Transaksi', _sHeader),
      ('Porsi (%)', _sHeader),
      ('Total Pengeluaran (Rp)', _sHeader),
    ]);
    if (report.expenseByCategory.isEmpty) {
      textRow([('Belum ada pengeluaran pada periode ini.', _sDataText)]);
    } else {
      final firstCatRow = r;
      for (final c in report.expenseByCategory) {
        rows.write(_rowXml(r, [
          _strCell('A', r, c.categoryName, _sDataText),
          _numCell('B', r, c.transactionCount, _sDataText),
          _numCell('C', r, c.percentage / 100.0, _sDataPct),
          _numCell('D', r, c.amount, _sDataIdr),
        ]));
        r++;
      }
      final lastCatRow = r - 1;
      rows.write(_rowXml(r, [
        _strCell('A', r, 'TOTAL PENGELUARAN', _sTotalText),
        _formulaCell(
          'B',
          r,
          'SUM(B$firstCatRow:B$lastCatRow)',
          report.expenseByCategory.fold<int>(0, (s, c) => s + c.transactionCount),
          _sTotalText,
        ),
        _numCell('C', r, 1.0, _sDataPct),
        _formulaCell(
          'D',
          r,
          'SUM(D$firstCatRow:D$lastCatRow)',
          report.expenseByCategory.fold<int>(0, (s, c) => s + c.amount),
          _sTotalIdr,
        ),
      ]));
      r++;
    }
    r++;

    // 6-Month Cash Flow Trend
    textRow([('TREN CASH FLOW 6 BULAN TERAKHIR', _sSection)]);
    textRow([
      ('Bulan', _sHeader),
      ('Pemasukan (Rp)', _sHeader),
      ('Pengeluaran (Rp)', _sHeader),
      ('Selisih Cash Flow (Rp)', _sHeader),
    ]);
    for (final pt in report.trend6Months) {
      final label = DateFormat('MMM yyyy', 'id_ID').format(pt.month);
      rows.write(_rowXml(r, [
        _strCell('A', r, label, _sDataText),
        _numCell('B', r, pt.income, _sDataIdr),
        _numCell('C', r, pt.expense, _sDataIdr),
        _formulaCell('D', r, 'B$r-C$r', pt.income - pt.expense, _sDataIdr),
      ]));
      r++;
    }
    r++;

    // Wallets Balance Summary
    if (wallets.isNotEmpty) {
      textRow([('RINGKASAN SALDO DOMPET', _sSection)]);
      textRow([
        ('Nama Dompet', _sHeader),
        ('Tipe', _sHeader),
        ('Visibilitas', _sHeader),
        ('Saldo Saat Ini (Rp)', _sHeader),
      ]);
      final firstWalletRow = r;
      for (final wb in wallets) {
        final w = wb.wallet;
        rows.write(_rowXml(r, [
          _strCell('A', r, w.name, _sDataText),
          _strCell('B', r, _walletTypeLabel(w.type), _sDataText),
          _strCell(
            'C',
            r,
            w.visibility == VisibilityScope.shared ? 'Keluarga' : 'Pribadi',
            _sDataText,
          ),
          _numCell('D', r, wb.balance, _sDataIdr),
        ]));
        r++;
      }
      final lastWalletRow = r - 1;
      rows.write(_rowXml(r, [
        _strCell('A', r, 'TOTAL SALDO', _sTotalText),
        _strCell('B', r, '', _sTotalText),
        _strCell('C', r, '', _sTotalText),
        _formulaCell(
          'D',
          r,
          'SUM(D$firstWalletRow:D$lastWalletRow)',
          totalWalletBalance,
          _sTotalIdr,
        ),
      ]));
      r++;
      r++;
    }

    // Optional AI Cash Flow Evaluation Narrative
    final trimmedAi = aiAnalysisText?.trim();
    if (trimmedAi != null && trimmedAi.isNotEmpty) {
      textRow([('ANALISA & REKOMENDASI AI', _sSection)]);
      final lines = const LineSplitter()
          .convert(trimmedAi)
          .where((l) => l.trim().isNotEmpty);
      for (final line in lines) {
        textRow([(line.trim(), _sWrap)]);
      }
    }

    return _wrapWorksheetXml(
      cols: const [34, 22, 18, 24],
      sheetData: rows.toString(),
    );
  }

  // ---------------------------------------------------------------------------
  // Sheet 2: Rincian Transaksi
  // ---------------------------------------------------------------------------

  static String _buildTransactionsSheetXml(
    List<TransactionWithDetails> transactions,
  ) {
    final rows = StringBuffer();
    var r = 1;

    final headers = [
      'Tanggal',
      'Jenis',
      'Kategori',
      'Toko / Merchant',
      'Dompet',
      'Dompet Tujuan',
      'Anggota',
      'Visibilitas',
      'Pemasukan (Rp)',
      'Pengeluaran (Rp)',
      'Transfer (Rp)',
      'Catatan',
    ];
    rows.write(_rowXml(r, [
      for (var i = 0; i < headers.length; i++)
        _strCell(_colLetter(i + 1), r, headers[i], _sHeader),
    ], height: 22));
    r++;

    var sumIn = 0;
    var sumOut = 0;
    var sumTransfer = 0;
    final firstDataRow = r;

    for (final item in transactions) {
      final tx = item.transaction;
      final dt =
          DateTime.fromMillisecondsSinceEpoch(tx.date, isUtc: true).toLocal();
      final inAmt = tx.type == TransactionType.income ? tx.amount : 0;
      final outAmt = tx.type == TransactionType.expense ? tx.amount : 0;
      final trAmt = tx.type == TransactionType.transfer ? tx.amount : 0;
      sumIn += inAmt;
      sumOut += outAmt;
      sumTransfer += trAmt;

      rows.write(_rowXml(r, [
        _strCell('A', r, DateFormatter.formatShortDate(dt), _sDataText),
        _strCell('B', r, _txTypeLabel(tx.type), _sDataText),
        _strCell(
          'C',
          r,
          item.category?.name ??
              (tx.type == TransactionType.transfer ? 'Transfer' : '-'),
          _sDataText,
        ),
        _strCell('D', r, tx.merchant ?? '', _sDataText),
        _strCell('E', r, item.wallet?.name ?? '-', _sDataText),
        _strCell('F', r, item.toWallet?.name ?? '', _sDataText),
        _strCell('G', r, item.member?.name ?? '', _sDataText),
        _strCell(
          'H',
          r,
          tx.visibility == VisibilityScope.shared ? 'Keluarga' : 'Pribadi',
          _sDataText,
        ),
        _numCell('I', r, inAmt, _sDataIdr),
        _numCell('J', r, outAmt, _sDataIdr),
        _numCell('K', r, trAmt, _sDataIdr),
        _strCell('L', r, tx.note ?? '', _sDataText),
      ]));
      r++;
    }

    if (transactions.isNotEmpty) {
      final lastDataRow = r - 1;
      rows.write(_rowXml(r, [
        _strCell('A', r, 'TOTAL', _sTotalText),
        _strCell('B', r, '${transactions.length} transaksi', _sTotalText),
        _strCell('C', r, '', _sTotalText),
        _strCell('D', r, '', _sTotalText),
        _strCell('E', r, '', _sTotalText),
        _strCell('F', r, '', _sTotalText),
        _strCell('G', r, '', _sTotalText),
        _strCell('H', r, '', _sTotalText),
        _formulaCell('I', r, 'SUM(I$firstDataRow:I$lastDataRow)', sumIn, _sTotalIdr),
        _formulaCell('J', r, 'SUM(J$firstDataRow:J$lastDataRow)', sumOut, _sTotalIdr),
        _formulaCell(
          'K',
          r,
          'SUM(K$firstDataRow:K$lastDataRow)',
          sumTransfer,
          _sTotalIdr,
        ),
        _strCell('L', r, '', _sTotalText),
      ]));
    }

    return _wrapWorksheetXml(
      cols: const [14, 14, 20, 26, 18, 18, 14, 12, 18, 18, 18, 30],
      sheetData: rows.toString(),
      freezeTopRow: true,
    );
  }

  // ---------------------------------------------------------------------------
  // Sheet 3: Anggaran & Tagihan
  // ---------------------------------------------------------------------------

  static String _buildBudgetsBillsSheetXml({
    required List<BudgetProgressItem> budgets,
    required List<RecurringBillWithDetails> bills,
    required DateTime month,
  }) {
    final rows = StringBuffer();
    var r = 1;
    final monthLabel = DateFormatter.formatMonthYear(month);

    rows.write(_rowXml(r, [
      _strCell('A', r, 'ANGGARAN BULANAN — $monthLabel', _sSection),
    ]));
    r++;
    rows.write(_rowXml(r, [
      _strCell('A', r, 'Kategori', _sHeader),
      _strCell('B', r, 'Batas Anggaran (Rp)', _sHeader),
      _strCell('C', r, 'Terpakai (Rp)', _sHeader),
      _strCell('D', r, 'Sisa (Rp)', _sHeader),
      _strCell('E', r, 'Pemakaian (%)', _sHeader),
      _strCell('F', r, 'Status', _sHeader),
    ]));
    r++;

    if (budgets.isEmpty) {
      rows.write(_rowXml(r, [
        _strCell('A', r, 'Belum ada anggaran yang diatur.', _sDataText),
      ]));
      r++;
    } else {
      for (final b in budgets) {
        final status = b.isOverBudget
            ? 'OVER BUDGET'
            : (b.isWarning ? 'HAMPIR HABIS' : 'AMAN');
        rows.write(_rowXml(r, [
          _strCell('A', r, b.category?.name ?? 'Kategori', _sDataText),
          _numCell('B', r, b.budget.limitAmount, _sDataIdr),
          _numCell('C', r, b.spentAmount, _sDataIdr),
          _formulaCell('D', r, 'B$r-C$r', b.remainingAmount, _sDataIdr),
          _numCell('E', r, b.ratio, _sDataPct),
          _strCell('F', r, status, _sDataText),
        ]));
        r++;
      }
    }
    r++;

    rows.write(_rowXml(r, [
      _strCell('A', r, 'TAGIHAN RUTIN — $monthLabel', _sSection),
    ]));
    r++;
    rows.write(_rowXml(r, [
      _strCell('A', r, 'Nama Tagihan', _sHeader),
      _strCell('B', r, 'Jatuh Tempo (Tgl)', _sHeader),
      _strCell('C', r, 'Nominal (Rp)', _sHeader),
      _strCell('D', r, 'Status', _sHeader),
      _strCell('E', r, 'Visibilitas', _sHeader),
    ]));
    r++;

    if (bills.isEmpty) {
      rows.write(_rowXml(r, [
        _strCell('A', r, 'Belum ada tagihan rutin aktif.', _sDataText),
      ]));
    } else {
      for (final item in bills) {
        final status = item.isPaidForMonth
            ? 'LUNAS'
            : (item.isOverdue ? 'TERLAMBAT' : 'BELUM BAYAR');
        rows.write(_rowXml(r, [
          _strCell('A', r, item.bill.name, _sDataText),
          _numCell('B', r, item.bill.dueDay, _sDataText),
          _numCell('C', r, item.bill.amount, _sDataIdr),
          _strCell('D', r, status, _sDataText),
          _strCell(
            'E',
            r,
            item.bill.visibility == VisibilityScope.shared
                ? 'Keluarga'
                : 'Pribadi',
            _sDataText,
          ),
        ]));
        r++;
      }
    }

    return _wrapWorksheetXml(
      cols: const [28, 22, 20, 20, 16, 18],
      sheetData: rows.toString(),
    );
  }

  // ---------------------------------------------------------------------------
  // OOXML Helpers
  // ---------------------------------------------------------------------------

  static String _wrapWorksheetXml({
    required List<double> cols,
    required String sheetData,
    bool freezeTopRow = false,
  }) {
    final colsXml = StringBuffer('<cols>');
    for (var i = 0; i < cols.length; i++) {
      colsXml.write(
        '<col min="${i + 1}" max="${i + 1}" width="${cols[i]}" customWidth="1"/>',
      );
    }
    colsXml.write('</cols>');

    final viewsXml = freezeTopRow
        ? '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
        : '<sheetViews><sheetView workbookViewId="0"/></sheetViews>';

    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '$viewsXml'
        '$colsXml'
        '<sheetData>$sheetData</sheetData>'
        '</worksheet>';
  }

  static String _rowXml(int rowIndex, List<String> cells, {double? height}) {
    final ht = height != null ? ' ht="$height" customHeight="1"' : '';
    return '<row r="$rowIndex"$ht>${cells.join()}</row>';
  }

  static String _strCell(String col, int row, String value, int style) {
    return '<c r="$col$row" s="$style" t="inlineStr"><is><t xml:space="preserve">${_escapeXml(value)}</t></is></c>';
  }

  static String _numCell(String col, int row, num value, int style) {
    return '<c r="$col$row" s="$style"><v>$value</v></c>';
  }

  static String _formulaCell(
    String col,
    int row,
    String formula,
    num cachedValue,
    int style,
  ) {
    return '<c r="$col$row" s="$style"><f>${_escapeXml(formula)}</f><v>$cachedValue</v></c>';
  }

  static String _colLetter(int colOneBased) {
    var n = colOneBased;
    final sb = StringBuffer();
    while (n > 0) {
      final rem = (n - 1) % 26;
      sb.writeCharCode(65 + rem);
      n = (n - 1) ~/ 26;
    }
    return sb.toString().split('').reversed.join();
  }

  static String _escapeXml(String input) {
    final sb = StringBuffer();
    for (final rune in input.runes) {
      // Strip illegal XML 1.0 control characters
      if ((rune >= 0x00 && rune <= 0x08) ||
          rune == 0x0B ||
          rune == 0x0C ||
          (rune >= 0x0E && rune <= 0x1F)) {
        continue;
      }
      switch (rune) {
        case 0x26: // &
          sb.write('&amp;');
          break;
        case 0x3C: // <
          sb.write('&lt;');
          break;
        case 0x3E: // >
          sb.write('&gt;');
          break;
        case 0x22: // "
          sb.write('&quot;');
          break;
        case 0x27: // '
          sb.write('&apos;');
          break;
        default:
          sb.writeCharCode(rune);
      }
    }
    return sb.toString();
  }

  static String _txTypeLabel(String type) {
    switch (type) {
      case TransactionType.income:
        return 'Pemasukan';
      case TransactionType.expense:
        return 'Pengeluaran';
      case TransactionType.transfer:
        return 'Transfer';
      default:
        return type;
    }
  }

  static String _walletTypeLabel(String type) {
    switch (type) {
      case WalletType.cash:
        return 'Tunai';
      case WalletType.bank:
        return 'Rekening Bank';
      case WalletType.ewallet:
        return 'E-Wallet';
      case WalletType.credit:
        return 'Kartu Kredit';
      default:
        return type;
    }
  }

  // ---------------------------------------------------------------------------
  // Static OOXML Boilerplate Parts
  // ---------------------------------------------------------------------------

  static const String _contentTypesXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '<Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '<Override PartName="/xl/worksheets/sheet3.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '</Types>';

  static const String _rootRelsXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';

  static const String _workbookXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets>'
      '<sheet name="Ringkasan Cash Flow" sheetId="1" r:id="rId1"/>'
      '<sheet name="Rincian Transaksi" sheetId="2" r:id="rId2"/>'
      '<sheet name="Anggaran &amp; Tagihan" sheetId="3" r:id="rId3"/>'
      '</sheets>'
      '</workbook>';

  static const String _workbookRelsXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>'
      '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet3.xml"/>'
      '<Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>';

  static const String _stylesXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<numFmts count="2">'
      '<numFmt numFmtId="164" formatCode="&quot;Rp &quot;#,##0;&quot;-Rp &quot;#,##0;&quot;Rp 0&quot;"/>'
      '<numFmt numFmtId="165" formatCode="0.0%"/>'
      '</numFmts>'
      '<fonts count="5">'
      '<font><sz val="10"/><name val="Calibri"/></font>'
      '<font><b/><sz val="14"/><color rgb="FF0E7C66"/><name val="Calibri"/></font>'
      '<font><b/><sz val="11"/><color rgb="FF0F172A"/><name val="Calibri"/></font>'
      '<font><b/><sz val="10"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>'
      '<font><b/><sz val="10"/><color rgb="FF0F172A"/><name val="Calibri"/></font>'
      '</fonts>'
      '<fills count="5">'
      '<fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFE6F4F1"/></patternFill></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FF0E7C66"/></patternFill></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFF1F5F9"/></patternFill></fill>'
      '</fills>'
      '<borders count="2">'
      '<border><left/><right/><top/><bottom/><diagonal/></border>'
      '<border>'
      '<left style="thin"><color rgb="FFCBD5E1"/></left>'
      '<right style="thin"><color rgb="FFCBD5E1"/></right>'
      '<top style="thin"><color rgb="FFCBD5E1"/></top>'
      '<bottom style="thin"><color rgb="FFCBD5E1"/></bottom>'
      '<diagonal/>'
      '</border>'
      '</borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="10">'
      // 0: default
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      // 1: title
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
      // 2: section
      '<xf numFmtId="0" fontId="2" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/>'
      // 3: table header
      '<xf numFmtId="0" fontId="3" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1"><alignment vertical="center"/></xf>'
      // 4: data text
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1"/>'
      // 5: data IDR
      '<xf numFmtId="164" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1"><alignment horizontal="right"/></xf>'
      // 6: data pct
      '<xf numFmtId="165" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1"><alignment horizontal="right"/></xf>'
      // 7: total text
      '<xf numFmtId="0" fontId="4" fillId="4" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1"/>'
      // 8: total IDR
      '<xf numFmtId="164" fontId="4" fillId="4" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1"><alignment horizontal="right"/></xf>'
      // 9: wrap paragraph
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment wrapText="1" vertical="top"/></xf>'
      '</cellXfs>'
      '</styleSheet>';
}
