import 'dart:typed_data';

import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/security/secure_storage_service.dart';
import 'package:si_hemat/core/utils/date_formatter.dart';
import 'package:si_hemat/features/google_drive/google_drive_models.dart';
import 'package:si_hemat/features/google_drive/mcp_drive_client.dart';
import 'package:si_hemat/features/reports/report_export_service.dart';

/// High-level service managing encrypted Google Drive / MCP configuration,
/// report generation (multi-sheet Excel `.xlsx` & Cash Flow Analysis PDF),
/// and direct uploads to Google Drive folders (`Laporan-Excel`, `Laporan-Cashflow`, `Mutasi`, `Backup`).
class GoogleDriveService {
  GoogleDriveService({
    required this.db,
    required this.keyStore,
    required this.reportExporter,
    McpDriveClient? client,
  }) : client = client ?? McpDriveClient();

  final AppDatabase db;
  final SecureKeyStore keyStore;
  final ReportExportService reportExporter;
  final McpDriveClient client;

  static const String xlsxMimeType =
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  static const String pdfMimeType = 'application/pdf';

  Future<DriveBridgeConfig> loadConfig() async {
    final rawMode = (await keyStore.read(SecureStorageKeys.driveBridgeMode)) ?? '';
    final mode = rawMode == DriveBridgeMode.mcpHttp
        ? DriveBridgeMode.mcpHttp
        : DriveBridgeMode.appsScript;
    final endpoint =
        (await keyStore.read(SecureStorageKeys.driveEndpointUrl)) ?? '';
    final token = (await keyStore.read(SecureStorageKeys.driveAuthToken)) ?? '';
    final folderName =
        (await keyStore.read(SecureStorageKeys.driveFolderName)) ?? 'Si-Hemat';
    final folderId =
        (await keyStore.read(SecureStorageKeys.driveFolderId)) ?? '';
    final uploadTool =
        (await keyStore.read(SecureStorageKeys.driveMcpUploadTool)) ?? '';
    final convertRaw =
        (await keyStore.read(SecureStorageKeys.driveConvertExcelToSheets)) ??
            'true';

    return DriveBridgeConfig(
      mode: mode,
      endpointUrl: endpoint,
      authToken: token,
      folderName: folderName.trim().isEmpty ? 'Si-Hemat' : folderName.trim(),
      folderId: folderId.trim(),
      mcpUploadTool: uploadTool.trim(),
      convertExcelToSheets: convertRaw != 'false',
    );
  }

  Future<void> saveConfig({
    String? mode,
    String? endpointUrl,
    String? authToken,
    String? folderName,
    String? folderId,
    String? mcpUploadTool,
    bool? convertExcelToSheets,
  }) async {
    if (mode != null) {
      await keyStore.write(SecureStorageKeys.driveBridgeMode, mode);
    }
    if (endpointUrl != null) {
      final normalized = McpDriveClient.normalizeEndpointUrl(endpointUrl);
      if (normalized.isEmpty) {
        await keyStore.delete(SecureStorageKeys.driveEndpointUrl);
      } else {
        await keyStore.write(SecureStorageKeys.driveEndpointUrl, normalized);
      }
    }
    if (authToken != null) {
      final trimmed = authToken.trim();
      if (trimmed.isEmpty) {
        await keyStore.delete(SecureStorageKeys.driveAuthToken);
      } else {
        await keyStore.write(SecureStorageKeys.driveAuthToken, trimmed);
      }
    }
    if (folderName != null) {
      final cleaned = folderName.trim();
      await keyStore.write(
        SecureStorageKeys.driveFolderName,
        cleaned.isEmpty ? 'Si-Hemat' : cleaned,
      );
    }
    if (folderId != null) {
      final cleaned = folderId.trim();
      if (cleaned.isEmpty) {
        await keyStore.delete(SecureStorageKeys.driveFolderId);
      } else {
        await keyStore.write(SecureStorageKeys.driveFolderId, cleaned);
      }
    }
    if (mcpUploadTool != null) {
      final cleaned = mcpUploadTool.trim();
      if (cleaned.isEmpty) {
        await keyStore.delete(SecureStorageKeys.driveMcpUploadTool);
      } else {
        await keyStore.write(SecureStorageKeys.driveMcpUploadTool, cleaned);
      }
    }
    if (convertExcelToSheets != null) {
      await keyStore.write(
        SecureStorageKeys.driveConvertExcelToSheets,
        convertExcelToSheets ? 'true' : 'false',
      );
    }
  }

  Future<DriveConnectionTestResult> testConnection({
    DriveBridgeConfig? overrideConfig,
  }) async {
    final config = overrideConfig ?? await loadConfig();
    return client.testAndDiscoverTools(config);
  }

  Future<List<DriveFileEntry>> listRecentFiles({
    String? subfolder,
    int limit = 20,
  }) async {
    final config = await loadConfig();
    return client.listFiles(config: config, subfolder: subfolder, limit: limit);
  }

  /// Generates a 3-sheet Excel `.xlsx` workbook for [month] and uploads it to
  /// Google Drive (`Laporan-Excel`), converting to Google Sheets when enabled.
  Future<DriveUploadResult> uploadMonthlyExcelReport({
    required String familyId,
    required DateTime month,
    String? visibilityFilter,
    String? aiAnalysisText,
  }) async {
    final config = await loadConfig();
    final data = await _collectMonthReportSnapshot(
      familyId: familyId,
      month: month,
      visibilityFilter: visibilityFilter,
    );

    final bytes = reportExporter.buildExcelBytes(
      familyName: data.familyName,
      report: data.report,
      transactions: data.transactions,
      wallets: data.wallets,
      budgets: data.budgets,
      bills: data.bills,
      scopeLabel: data.scopeLabel,
      aiAnalysisText: aiAnalysisText,
    );

    final mKey = DateFormatter.monthKey(month);
    final safeFam = _safeSlug(data.familyName);
    final fileName = 'SiHemat_CashFlow_${safeFam}_$mKey.xlsx';

    return client.uploadFile(
      config: config,
      fileName: fileName,
      bytes: bytes,
      mimeType: xlsxMimeType,
      subfolder: 'Laporan-Excel',
      convertToSheets: config.convertExcelToSheets,
    );
  }

  /// Generates a printable Cash Flow Analysis PDF (optionally including AI evaluation)
  /// and uploads it to Google Drive (`Laporan-Cashflow`).
  Future<DriveUploadResult> uploadMonthlyPdfReport({
    required String familyId,
    required DateTime month,
    String? visibilityFilter,
    String? aiAnalysisText,
  }) async {
    final config = await loadConfig();
    final data = await _collectMonthReportSnapshot(
      familyId: familyId,
      month: month,
      visibilityFilter: visibilityFilter,
    );

    final bytes = await reportExporter.buildPdfBytes(
      familyName: data.familyName,
      report: data.report,
      transactions: data.transactions,
      wallets: data.wallets,
      budgets: data.budgets,
      bills: data.bills,
      scopeLabel: data.scopeLabel,
      aiAnalysisText: aiAnalysisText,
    );

    final mKey = DateFormatter.monthKey(month);
    final safeFam = _safeSlug(data.familyName);
    final prefix = (aiAnalysisText != null && aiAnalysisText.trim().isNotEmpty)
        ? 'SiHemat_AnalisaAI_CashFlow'
        : 'SiHemat_Laporan_CashFlow';
    final fileName = '${prefix}_${safeFam}_$mKey.pdf';

    return client.uploadFile(
      config: config,
      fileName: fileName,
      bytes: bytes,
      mimeType: pdfMimeType,
      subfolder: 'Laporan-Cashflow',
      convertToSheets: false,
    );
  }

  /// Uploads any PDF (e.g. bank statement / mutasi rekening), image, CSV, or
  /// encrypted `.sihemat` backup file directly to Google Drive.
  Future<DriveUploadResult> uploadDocument({
    required Uint8List bytes,
    required String fileName,
    String? mimeType,
    String subfolder = 'Mutasi',
    bool convertToSheets = false,
  }) async {
    final config = await loadConfig();
    final resolvedMime = mimeType ?? inferMimeType(fileName);
    return client.uploadFile(
      config: config,
      fileName: fileName,
      bytes: bytes,
      mimeType: resolvedMime,
      subfolder: subfolder,
      convertToSheets: convertToSheets,
    );
  }

  static String inferMimeType(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.pdf')) return pdfMimeType;
    if (lower.endsWith('.xlsx')) return xlsxMimeType;
    if (lower.endsWith('.csv')) return 'text/csv';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.sihemat') || lower.endsWith('.json')) {
      return 'application/json';
    }
    return 'application/octet-stream';
  }

  Future<
      ({
        String familyName,
        String scopeLabel,
        MonthlyReportData report,
        List<TransactionWithDetails> transactions,
        List<WalletWithBalance> wallets,
        List<BudgetProgressItem> budgets,
        List<RecurringBillWithDetails> bills,
      })> _collectMonthReportSnapshot({
    required String familyId,
    required DateTime month,
    String? visibilityFilter,
  }) async {
    final family = await db.getActiveFamily();
    final report = await db.getMonthlyReport(
      familyId,
      month: month,
      visibilityFilter: visibilityFilter,
    );
    final transactions = await db.getTransactionsDetailed(
      familyId,
      month: month,
      visibilityFilter: visibilityFilter,
    );
    final wallets = await db.getWalletsWithBalance(
      familyId,
      visibilityFilter: visibilityFilter,
    );
    final budgets = await db.getBudgetsWithProgress(
      familyId,
      month: month,
      visibilityFilter: visibilityFilter,
    );
    final bills = await db.getRecurringBills(
      familyId,
      month: month,
      visibilityFilter: visibilityFilter,
    );
    final scopeLabel = visibilityFilter == VisibilityScope.shared
        ? 'Keluarga (Shared)'
        : visibilityFilter == VisibilityScope.personal
            ? 'Pribadi (Personal)'
            : 'Semua (Keluarga + Pribadi)';

    return (
      familyName: family?.name ?? 'Keluarga',
      scopeLabel: scopeLabel,
      report: report,
      transactions: transactions,
      wallets: wallets,
      budgets: budgets,
      bills: bills,
    );
  }

  static String _safeSlug(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty ? 'Keluarga' : cleaned;
  }
}
