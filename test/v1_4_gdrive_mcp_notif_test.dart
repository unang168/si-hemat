import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/core/database/app_database.dart';
import 'package:si_hemat/core/security/secure_storage_service.dart';
import 'package:si_hemat/features/ai_assistant/ai_finance_service.dart';
import 'package:si_hemat/features/ai_assistant/ai_models.dart';
import 'package:si_hemat/features/ai_assistant/gemini_client.dart';
import 'package:si_hemat/features/ai_assistant/nine_router_client.dart';
import 'package:si_hemat/features/budgets/bill_notification_service.dart';
import 'package:si_hemat/features/budgets/budget_bill_service.dart';
import 'package:si_hemat/features/google_drive/google_drive_models.dart';
import 'package:si_hemat/features/google_drive/google_drive_service.dart';
import 'package:si_hemat/features/google_drive/mcp_drive_client.dart';
import 'package:si_hemat/features/onboarding/onboarding_service.dart';
import 'package:si_hemat/features/reports/excel_report_builder.dart';
import 'package:si_hemat/features/reports/report_export_service.dart';
import 'package:si_hemat/features/transactions/transaction_service.dart';

class _MemKeyStore implements SecureKeyStore {
  final Map<String, String> _map = {};
  @override
  Future<void> delete(String key) async => _map.remove(key);
  @override
  Future<String?> read(String key) async => _map[key];
  @override
  Future<void> write(String key, String value) async => _map[key] = value;
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID');
  });

  group('v1.4: Custom Notification Time (HH:mm)', () {
    test('persists custom hour & minute and schedules H-2 / Hari-H accurately',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      final keys = _MemKeyStore();
      final svc = BillNotificationService(db: db, keyStore: keys);

      await svc.setReminderTime(hour: 6, minute: 45);
      final loaded = await svc.loadSettings();
      expect(loaded.hour, 6);
      expect(loaded.minute, 45);
      expect(loaded.formattedTime, '06:45');

      const bill = RecurringBill(
        id: 'b-1',
        familyId: 'fam-1',
        walletId: null,
        categoryId: 'cat-1',
        name: 'Internet Fiber',
        amount: 350000,
        dueDay: 15,
        startMonth: null,
        endMonth: null,
        lastPaidMonth: null,
        paidMonths: '',
        isActive: true,
        visibility: VisibilityScope.shared,
        createdAt: 1,
        updatedAt: 1,
        updatedByDeviceId: 'dev-1',
        isDeleted: false,
      );

      // At 06:44 on Dec 13 -> Dec 13 06:45 (H-2) IS still in the future!
      final beforeMinute = BillNotificationPlanner.planReminders(
        bills: const [bill],
        now: DateTime(2026, 12, 13, 6, 44),
        reminderHour: loaded.hour,
        reminderMinute: loaded.minute,
      );
      expect(beforeMinute.first.scheduledAt, DateTime(2026, 12, 13, 6, 45));

      // At 06:46 on Dec 13 -> Dec 13 06:45 has passed; next is Dec 15 06:45!
      final afterMinute = BillNotificationPlanner.planReminders(
        bills: const [bill],
        now: DateTime(2026, 12, 13, 6, 46),
        reminderHour: loaded.hour,
        reminderMinute: loaded.minute,
      );
      expect(afterMinute.first.scheduledAt, DateTime(2026, 12, 15, 6, 45));

      await db.close();
    });
  });

  group('v1.4: Multi-Sheet Excel (.xlsx) & Cashflow Analysis PDF', () {
    test('builds valid 3-sheet OOXML .xlsx workbook & Unicode-safe Cashflow PDF',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      final keys = _MemKeyStore();
      final onboarding = OnboardingService(db: db, keyStore: keys);
      final txService = TransactionService(
        db: db,
        keyStore: keys,
        onboarding: onboarding,
      );
      final notifService = BillNotificationService(db: db, keyStore: keys);
      final budgetBill = BudgetBillService(
        db: db,
        keyStore: keys,
        onboarding: onboarding,
        notifications: notifService,
      );

      final created = await onboarding.createNewFamily(
        familyName: 'Keluarga Erwin & Sinta',
        adminName: 'Erwin',
        paydayDay: 25,
        initialCashBalance: 2000000,
      );
      final wallets = await db.getWalletsWithBalance(created.familyId);
      final cats = await db.watchCategories(created.familyId).first;
      final foodCat = cats.firstWhere((c) => c.type == CategoryType.expense);
      final salaryCat = cats.firstWhere((c) => c.type == CategoryType.income);

      final month = DateTime(2026, 12, 1);
      await txService.createTransaction(
        familyId: created.familyId,
        sourceWallet: wallets.first.wallet,
        categoryId: salaryCat.id,
        type: TransactionType.income,
        amount: 10000000,
        date: DateTime(2026, 12, 1, 9, 0),
        merchant: 'PT Maju Jaya',
      );
      await txService.createTransaction(
        familyId: created.familyId,
        sourceWallet: wallets.first.wallet,
        categoryId: foodCat.id,
        type: TransactionType.expense,
        amount: 450000,
        date: DateTime(2026, 12, 5, 12, 30),
        merchant: 'Supermarket & Dapur <Test>',
        note: 'Belanja mingguan "hemat"',
      );
      await budgetBill.saveBudget(
        familyId: created.familyId,
        categoryId: foodCat.id,
        month: month,
        limitAmount: 2500000,
      );
      await budgetBill.createBill(
        familyId: created.familyId,
        name: 'Listrik PLN',
        amount: 600000,
        dueDay: 20,
        categoryId: foodCat.id,
        visibility: VisibilityScope.shared,
      );

      final report = await db.getMonthlyReport(created.familyId, month: month);
      final txs =
          await db.getTransactionsDetailed(created.familyId, month: month);
      final walletsAfter = await db.getWalletsWithBalance(created.familyId);
      final budgets =
          await db.getBudgetsWithProgress(created.familyId, month: month);
      final bills =
          await db.getRecurringBills(created.familyId, month: month);

      const aiNote =
          '• Saving rate sangat sehat (95%)!\n→ Pertahankan pos makan di bawah Rp 2.500.000 — mantap 👍';

      // 1. Validate OOXML .xlsx
      final xlsxBytes = ExcelReportBuilder.buildMonthlyWorkbook(
        familyName: 'Keluarga Erwin & Sinta',
        report: report,
        transactions: txs,
        wallets: walletsAfter,
        budgets: budgets,
        bills: bills,
        aiAnalysisText: aiNote,
      );
      expect(xlsxBytes.length, greaterThan(1000));
      // ZIP magic bytes PK\x03\x04
      expect(xlsxBytes[0], 0x50);
      expect(xlsxBytes[1], 0x4B);

      final archive = ZipDecoder().decodeBytes(xlsxBytes);
      final fileNames = archive.files.map((f) => f.name).toSet();
      expect(
        fileNames,
        containsAll([
          '[Content_Types].xml',
          '_rels/.rels',
          'xl/workbook.xml',
          'xl/_rels/workbook.xml.rels',
          'xl/styles.xml',
          'xl/worksheets/sheet1.xml',
          'xl/worksheets/sheet2.xml',
          'xl/worksheets/sheet3.xml',
        ]),
      );

      String readEntry(String name) {
        final f = archive.files.firstWhere((e) => e.name == name);
        return utf8.decode(f.content as List<int>);
      }

      final sheet1 = readEntry('xl/worksheets/sheet1.xml');
      final sheet2 = readEntry('xl/worksheets/sheet2.xml');
      final sheet3 = readEntry('xl/worksheets/sheet3.xml');

      expect(sheet1, contains('Keluarga Erwin &amp; Sinta'));
      expect(sheet1, contains('ANALISA &amp; REKOMENDASI AI'));
      expect(sheet1, contains('TREN CASH FLOW 6 BULAN TERAKHIR'));
      expect(sheet2, contains('Supermarket &amp; Dapur &lt;Test&gt;'));
      expect(sheet2, contains('SUM(I2:I3)'));
      expect(sheet2, contains('SUM(J2:J3)'));
      expect(sheet3, contains('Listrik PLN'));
      expect(sheet3, contains('2500000'));

      // 2. Validate Cashflow Analysis PDF (including Unicode sanitization)
      const exporter = ReportExportService();
      final pdfBytes = await exporter.buildPdfBytes(
        familyName: 'Keluarga Erwin & Sinta',
        report: report,
        transactions: txs,
        wallets: walletsAfter,
        budgets: budgets,
        bills: bills,
        scopeLabel: 'Semua (Keluarga + Pribadi)',
        aiAnalysisText: aiNote,
      );
      expect(pdfBytes.length, greaterThan(1000));
      expect(utf8.decode(pdfBytes.sublist(0, 5)), '%PDF-');

      await db.close();
    });
  });

  group('v1.4: Hybrid Google Drive MCP Client (Apps Script + Remote MCP HTTP)',
      () {
    test(
      'Apps Script mode handles HTTP 302 -> GET redirect, token auth, tools/list, and upload_file',
      () async {
        final pendingEchoResponses = <String, String>{};
        var redirectSeq = 0;
        String? capturedTokenQuery;
        Map<String, dynamic>? capturedUploadArgs;

        final dio = Dio();
        dio.httpClientAdapter = _MockAdapter((options) async {
          if (options.method == 'GET' &&
              options.path.contains('script.googleusercontent.com/echo')) {
            final key = options.uri.queryParameters['k']!;
            return ResponseBody.fromString(
              pendingEchoResponses[key]!,
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }

          capturedTokenQuery = options.uri.queryParameters['token'];
          final body = jsonDecode(options.data as String) as Map<String, dynamic>;
          final method = body['method'] as String;
          final id = body['id'];

          late Map<String, dynamic> rpcResp;
          if (method == 'initialize') {
            rpcResp = {
              'jsonrpc': '2.0',
              'id': id,
              'result': {
                'protocolVersion': '2025-03-26',
                'serverInfo': {
                  'name': 'si-hemat-gdrive-mcp',
                  'version': '1.4.0',
                },
              },
            };
          } else if (method == 'tools/list') {
            rpcResp = {
              'jsonrpc': '2.0',
              'id': id,
              'result': {
                'tools': [
                  {'name': 'upload_file', 'description': 'Upload to Drive'},
                  {'name': 'list_files', 'description': 'List Drive files'},
                ],
              },
            };
          } else if (method == 'tools/call') {
            final params = body['params'] as Map<String, dynamic>;
            capturedUploadArgs = params['arguments'] as Map<String, dynamic>;
            rpcResp = {
              'jsonrpc': '2.0',
              'id': id,
              'result': {
                'isError': false,
                'content': [
                  {
                    'type': 'text',
                    'text': jsonEncode({
                      'fileId': 'sheet-999',
                      'fileName': 'SiHemat_CashFlow_2026-12',
                      'mimeType': 'application/vnd.google-apps.spreadsheet',
                      'webViewLink':
                          'https://docs.google.com/spreadsheets/d/sheet-999/edit',
                      'folderPath': 'Si-Hemat/Laporan-Excel',
                      'isGoogleSheet': true,
                      'message': 'Berhasil membuat Google Sheets!',
                    }),
                  },
                ],
              },
            };
          } else {
            rpcResp = {'jsonrpc': '2.0', 'id': id, 'result': {}};
          }

          final echoKey = 'echo_${++redirectSeq}';
          pendingEchoResponses[echoKey] = jsonEncode(rpcResp);
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [
                'https://script.googleusercontent.com/echo?k=$echoKey',
              ],
            },
          );
        });

        final client = McpDriveClient(dio: dio);
        const cfg = DriveBridgeConfig(
          mode: DriveBridgeMode.appsScript,
          endpointUrl: 'https://script.google.com/macros/s/AKfycb_test/exec',
          authToken: 'secret-123',
          folderName: 'Si-Hemat',
          folderId: '',
          mcpUploadTool: '',
          convertExcelToSheets: true,
        );

        final testRes = await client.testAndDiscoverTools(cfg);
        expect(testRes.serverName, 'si-hemat-gdrive-mcp');
        expect(testRes.tools.map((t) => t.name), ['upload_file', 'list_files']);
        expect(capturedTokenQuery, 'secret-123');

        final uploadRes = await client.uploadFile(
          config: cfg,
          fileName: 'SiHemat_CashFlow_2026-12.xlsx',
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          mimeType: GoogleDriveService.xlsxMimeType,
          subfolder: 'Laporan-Excel',
        );
        expect(uploadRes.fileId, 'sheet-999');
        expect(uploadRes.isGoogleSheet, isTrue);
        expect(uploadRes.webViewLink, contains('spreadsheets/d/sheet-999'));
        expect(capturedUploadArgs?['subfolder'], 'Laporan-Excel');
        expect(capturedUploadArgs?['convertToSheets'], isTrue);
      },
    );

    test(
      'Remote MCP HTTP mode negotiates Mcp-Session-Id, parses SSE frames, and maps custom tool schemas',
      () async {
        String? capturedAuthHeader;
        String? capturedSessionHeader;
        String? calledToolName;
        Map<String, dynamic>? calledArgs;

        final dio = Dio();
        dio.httpClientAdapter = _MockAdapter((options) async {
          capturedAuthHeader = options.headers['Authorization']?.toString();
          final body = jsonDecode(options.data as String) as Map<String, dynamic>;
          final method = body['method'] as String;
          final id = body['id'];

          if (method == 'initialize') {
            return ResponseBody.fromString(
              'event: message\ndata: ${jsonEncode({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'protocolVersion': '2025-03-26',
                  'serverInfo': {'name': 'custom-gdrive-mcp', 'version': '2.1'},
                },
              })}\n\n',
              200,
              headers: {
                Headers.contentTypeHeader: ['text/event-stream'],
                'mcp-session-id': ['sess-xyz-777'],
              },
            );
          }
          if (method == 'notifications/initialized') {
            return ResponseBody.fromString('', 202);
          }
          capturedSessionHeader = options.headers['Mcp-Session-Id']?.toString();
          if (method == 'tools/list') {
            return ResponseBody.fromString(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'tools': [
                    {
                      'name': 'gdrive_upload_blob',
                      'description': 'Uploads base64 document to Google Drive',
                      'inputSchema': {
                        'type': 'object',
                        'properties': {
                          'filename': {'type': 'string'},
                          'dataBase64': {'type': 'string'},
                          'mime_type': {'type': 'string'},
                          'parent_id': {'type': 'string'},
                        },
                      },
                    },
                  ],
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (method == 'tools/call') {
            final params = body['params'] as Map<String, dynamic>;
            calledToolName = params['name'] as String;
            calledArgs = params['arguments'] as Map<String, dynamic>;
            return ResponseBody.fromString(
              'data: ${jsonEncode({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'isError': false,
                  'content': [
                    {
                      'type': 'text',
                      'text': jsonEncode({
                        'id': 'pdf-42',
                        'name': 'mutasi_nov.pdf',
                        'webViewLink': 'https://drive.google.com/file/d/pdf-42/view',
                      }),
                    },
                  ],
                },
              })}\n\n',
              200,
              headers: {
                Headers.contentTypeHeader: ['text/event-stream'],
              },
            );
          }
          return ResponseBody.fromString('{}', 200);
        });

        final client = McpDriveClient(dio: dio);
        const cfg = DriveBridgeConfig(
          mode: DriveBridgeMode.mcpHttp,
          endpointUrl: 'https://mcp.example.com/gdrive',
          authToken: 'mcp-bearer-token',
          folderName: 'Si-Hemat',
          folderId: 'folder-abc',
          mcpUploadTool: '',
          convertExcelToSheets: false,
        );

        final res = await client.uploadFile(
          config: cfg,
          fileName: 'mutasi_nov.pdf',
          bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
          mimeType: 'application/pdf',
          subfolder: 'Mutasi',
        );

        expect(capturedAuthHeader, 'Bearer mcp-bearer-token');
        expect(capturedSessionHeader, 'sess-xyz-777');
        expect(calledToolName, 'gdrive_upload_blob');
        expect(calledArgs?['filename'], 'mutasi_nov.pdf');
        expect(calledArgs?['dataBase64'], base64Encode([0x25, 0x50, 0x44, 0x46]));
        expect(calledArgs?['mime_type'], 'application/pdf');
        expect(calledArgs?['parent_id'], 'folder-abc');
        expect(res.fileId, 'pdf-42');
        expect(res.webViewLink, 'https://drive.google.com/file/d/pdf-42/view');
      },
    );
  });

  group('v1.4: AI Chat Intent + Auto Google Drive MCP Execution', () {
    test('detects Drive intents accurately for Indonesian & English prompts', () {
      expect(
        AiFinanceService.detectDriveIntent(
          'Analisa cash flow bulan ini lalu generate laporan Excel & upload ke Google Drive.',
        ),
        DriveChatIntent.uploadExcel,
      );
      expect(
        AiFinanceService.detectDriveIntent(
          'Buatkan laporan analisa cash flow PDF dan simpan ke Drive',
        ),
        DriveChatIntent.uploadPdf,
      );
      expect(
        AiFinanceService.detectDriveIntent(
          'Upload laporan Excel dan PDF bulan ini ke Google Drive',
        ),
        DriveChatIntent.uploadBoth,
      );
      expect(
        AiFinanceService.detectDriveIntent(
          'Lihat daftar file di Google Drive Si-Hemat',
        ),
        DriveChatIntent.listFiles,
      );
      expect(
        AiFinanceService.detectDriveIntent(
          'Pengeluaran terbesar bulan ini di kategori apa saja?',
        ),
        DriveChatIntent.none,
      );
    });

    test(
      'askFinancialQuestion executes Excel MCP upload automatically with AI evaluation embedded',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        final keys = _MemKeyStore();
        final onboarding = OnboardingService(db: db, keyStore: keys);
        final txService = TransactionService(
          db: db,
          keyStore: keys,
          onboarding: onboarding,
        );
        final created = await onboarding.createNewFamily(
          familyName: 'Keluarga Erwin',
          adminName: 'Erwin',
          paydayDay: 25,
          initialCashBalance: 1500000,
        );

        // Mock 9Router LLM response
        final aiDio = Dio();
        aiDio.httpClientAdapter = _MockAdapter((options) async {
          return ResponseBody.fromString(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {
                    'content':
                        'Cash flow bulan ini positif! Saldo aman di Rp 1.500.000.',
                  },
                },
              ],
            })}\n\ndata: [DONE]\n',
            200,
            headers: {
              Headers.contentTypeHeader: ['text/event-stream'],
            },
          );
        });

        // Mock Google Drive MCP server capturing uploaded Excel bytes
        Uint8List? uploadedExcelBytes;
        final driveDio = Dio();
        driveDio.httpClientAdapter = _MockAdapter((options) async {
          final body = jsonDecode(options.data as String) as Map<String, dynamic>;
          final method = body['method'] as String;
          final id = body['id'];
          if (method == 'initialize') {
            return ResponseBody.fromString(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'serverInfo': {'name': 'si-hemat-gdrive-mcp', 'version': '1.4.0'},
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (method == 'tools/call') {
            final args = (body['params'] as Map)['arguments'] as Map;
            uploadedExcelBytes = base64Decode(args['contentBase64'] as String);
            return ResponseBody.fromString(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'isError': false,
                  'content': [
                    {
                      'type': 'text',
                      'text': jsonEncode({
                        'fileId': 'xl-123',
                        'fileName': args['fileName'],
                        'webViewLink':
                            'https://docs.google.com/spreadsheets/d/xl-123/edit',
                        'folderPath': 'Si-Hemat/Laporan-Excel',
                        'isGoogleSheet': true,
                        'message':
                            'Berhasil upload Excel ke Google Drive (Si-Hemat/Laporan-Excel)',
                      }),
                    },
                  ],
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return ResponseBody.fromString(
            jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': {}}),
            200,
          );
        });

        final aiService = AiFinanceService(
          db: db,
          keyStore: keys,
          geminiClient: GeminiInteractionsClient(),
          nineRouterClient: NineRouterClient(dio: aiDio, retryDelay: Duration.zero),
          transactionService: txService,
        );
        await aiService.saveConfig(
          provider: AiProviderType.nineRouter,
          nineRouterBaseUrl: 'http://192.168.1.10:20128',
          nineRouterModel: 'sihemat-fast',
        );

        final driveService = GoogleDriveService(
          db: db,
          keyStore: keys,
          reportExporter: const ReportExportService(),
          client: McpDriveClient(dio: driveDio),
        );
        await driveService.saveConfig(
          mode: DriveBridgeMode.appsScript,
          endpointUrl: 'https://script.google.com/macros/s/demo/exec',
        );

        final answer = await aiService.askFinancialQuestion(
          familyId: created.familyId,
          question:
              'Analisa cash flow bulan ini lalu generate laporan Excel & upload ke Google Drive.',
          month: DateTime(2026, 12, 1),
          googleDriveService: driveService,
        );

        expect(answer, contains('Cash flow bulan ini positif!'));
        expect(answer, contains('Status Google Drive MCP:'));
        expect(
          answer,
          contains('https://docs.google.com/spreadsheets/d/xl-123/edit'),
        );
        expect(uploadedExcelBytes, isNotNull);

        // Verify the uploaded .xlsx actually embeds the AI analysis text!
        final zip = ZipDecoder().decodeBytes(uploadedExcelBytes!);
        final sheet1Xml = utf8.decode(
          zip.files
              .firstWhere((f) => f.name == 'xl/worksheets/sheet1.xml')
              .content as List<int>,
        );
        expect(sheet1Xml, contains('Cash flow bulan ini positif!'));

        await db.close();
      },
    );
  });
}
