import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:si_hemat/app/providers.dart';
import 'package:si_hemat/app/theme/app_theme.dart';
import 'package:si_hemat/core/utils/date_formatter.dart';
import 'package:si_hemat/features/google_drive/google_drive_models.dart';

class GoogleDriveSettingsScreen extends ConsumerStatefulWidget {
  const GoogleDriveSettingsScreen({super.key});

  @override
  ConsumerState<GoogleDriveSettingsScreen> createState() =>
      _GoogleDriveSettingsScreenState();
}

class _GoogleDriveSettingsScreenState
    extends ConsumerState<GoogleDriveSettingsScreen> {
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  final _folderNameCtrl = TextEditingController();
  final _folderIdCtrl = TextEditingController();
  final _uploadToolCtrl = TextEditingController();

  String _mode = DriveBridgeMode.appsScript;
  bool _convertToSheets = true;
  bool _obscureToken = true;

  bool _loading = true;
  bool _testing = false;
  bool _uploading = false;
  bool _loadingFiles = false;

  String? _statusMessage;
  bool _statusIsError = false;
  String? _lastUploadLink;
  List<McpToolInfo> _discoveredTools = const [];
  List<DriveFileEntry> _recentFiles = const [];

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    final cfg = await ref.read(googleDriveServiceProvider).loadConfig();
    if (!mounted) return;
    setState(() {
      _mode = cfg.mode;
      _urlCtrl.text = cfg.endpointUrl;
      _tokenCtrl.text = cfg.authToken;
      _folderNameCtrl.text = cfg.folderName;
      _folderIdCtrl.text = cfg.folderId;
      _uploadToolCtrl.text = cfg.mcpUploadTool;
      _convertToSheets = cfg.convertExcelToSheets;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _folderNameCtrl.dispose();
    _folderIdCtrl.dispose();
    _uploadToolCtrl.dispose();
    super.dispose();
  }

  DriveBridgeConfig _currentFormConfig() {
    return DriveBridgeConfig(
      mode: _mode,
      endpointUrl: _urlCtrl.text.trim(),
      authToken: _tokenCtrl.text.trim(),
      folderName: _folderNameCtrl.text.trim().isEmpty
          ? 'Si-Hemat'
          : _folderNameCtrl.text.trim(),
      folderId: _folderIdCtrl.text.trim(),
      mcpUploadTool: _uploadToolCtrl.text.trim(),
      convertExcelToSheets: _convertToSheets,
    );
  }

  Future<void> _persistConfig() async {
    final cfg = _currentFormConfig();
    await ref.read(googleDriveServiceProvider).saveConfig(
          mode: cfg.mode,
          endpointUrl: cfg.endpointUrl,
          authToken: cfg.authToken,
          folderName: cfg.folderName,
          folderId: cfg.folderId,
          mcpUploadTool: cfg.mcpUploadTool,
          convertExcelToSheets: cfg.convertExcelToSheets,
        );
    ref.invalidate(driveBridgeConfigProvider);
  }

  Future<void> _saveOnly() async {
    await _persistConfig();
    if (!mounted) return;
    setState(() {
      _statusMessage = 'Pengaturan Google Drive MCP tersimpan aman di perangkat Anda.';
      _statusIsError = false;
      _lastUploadLink = null;
    });
  }

  Future<void> _saveAndTest() async {
    if (_urlCtrl.text.trim().isEmpty) {
      setState(() {
        _statusMessage = _mode == DriveBridgeMode.appsScript
            ? 'Masukkan URL Web App Google Apps Script (.../exec) terlebih dahulu.'
            : 'Masukkan URL Remote MCP Server (HTTP) terlebih dahulu.';
        _statusIsError = true;
      });
      return;
    }

    setState(() {
      _testing = true;
      _statusMessage = null;
      _lastUploadLink = null;
    });
    try {
      await _persistConfig();
      final res = await ref.read(googleDriveServiceProvider).testConnection();
      if (!mounted) return;
      setState(() {
        _discoveredTools = res.tools;
        if (_uploadToolCtrl.text.trim().isEmpty && res.tools.isNotEmpty) {
          final uploadCandidate = res.tools
              .where((t) => t.name.toLowerCase().contains('upload'))
              .firstOrNull;
          if (uploadCandidate != null) {
            _uploadToolCtrl.text = uploadCandidate.name;
          }
        }
        _statusMessage = res.message;
        _statusIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.toString();
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _copyAppsScriptTemplate() async {
    await Clipboard.setData(
      const ClipboardData(text: GoogleAppsScriptTemplate.source),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Script Google Drive MCP (.gs) disalin! Tempel di script.google.com lalu Deploy sebagai Web App.',
        ),
      ),
    );
  }

  Future<void> _showScriptPreviewDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Template Google Apps Script MCP'),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: SingleChildScrollView(
            child: SelectableText(
              GoogleAppsScriptTemplate.source,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(110, 42)),
            onPressed: () {
              Clipboard.setData(
                const ClipboardData(text: GoogleAppsScriptTemplate.source),
              );
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Kode script disalin ke clipboard!')),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('Salin'),
          ),
        ],
      ),
    );
  }

  Future<void> _quickUploadReport({required bool asExcel}) async {
    final family = ref.read(activeFamilyProvider).value;
    if (family == null) return;
    if (_urlCtrl.text.trim().isEmpty) {
      setState(() {
        _statusMessage = 'Isi URL Google Drive / MCP terlebih dahulu.';
        _statusIsError = true;
      });
      return;
    }

    setState(() {
      _uploading = true;
      _statusMessage = null;
      _lastUploadLink = null;
    });
    try {
      await _persistConfig();
      final month = ref.read(reportMonthProvider);
      final scope = ref.read(scopeFilterProvider);
      final drive = ref.read(googleDriveServiceProvider);
      final res = asExcel
          ? await drive.uploadMonthlyExcelReport(
              familyId: family.id,
              month: month,
              visibilityFilter: scope,
            )
          : await drive.uploadMonthlyPdfReport(
              familyId: family.id,
              month: month,
              visibilityFilter: scope,
            );
      if (!mounted) return;
      setState(() {
        _statusMessage = res.message;
        _statusIsError = false;
        _lastUploadLink = res.webViewLink.isNotEmpty ? res.webViewLink : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.toString();
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _quickUploadCustomFile() async {
    if (_urlCtrl.text.trim().isEmpty) {
      setState(() {
        _statusMessage = 'Isi URL Google Drive / MCP terlebih dahulu.';
        _statusIsError = true;
      });
      return;
    }

    ref.read(suppressAutoLockProvider.notifier).setSuppressed(true);
    PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const [
          'pdf',
          'xlsx',
          'csv',
          'jpg',
          'jpeg',
          'png',
          'sihemat',
        ],
      );
    } finally {
      ref.read(suppressAutoLockProvider.notifier).setSuppressed(false);
    }
    if (picked == null || !mounted) return;

    setState(() {
      _uploading = true;
      _statusMessage = null;
      _lastUploadLink = null;
    });
    try {
      await _persistConfig();
      final bytes = await picked.readAsBytes();
      final name = picked.name;
      final lower = name.toLowerCase();
      final subfolder = lower.endsWith('.sihemat')
          ? 'Backup'
          : (lower.endsWith('.pdf') ? 'Mutasi' : 'Dokumen');
      final res = await ref.read(googleDriveServiceProvider).uploadDocument(
            bytes: bytes,
            fileName: name,
            subfolder: subfolder,
          );
      if (!mounted) return;
      setState(() {
        _statusMessage = res.message;
        _statusIsError = false;
        _lastUploadLink = res.webViewLink.isNotEmpty ? res.webViewLink : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.toString();
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _refreshDriveFiles() async {
    if (_urlCtrl.text.trim().isEmpty) return;
    setState(() => _loadingFiles = true);
    try {
      await _persistConfig();
      final list = await ref.read(googleDriveServiceProvider).listRecentFiles();
      if (!mounted) return;
      setState(() {
        _recentFiles = list;
        if (list.isEmpty) {
          _statusMessage =
              'Folder Drive terhubung, namun belum ada file tersimpan di sana.';
          _statusIsError = false;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.toString();
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _loadingFiles = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isAppsScript = _mode == DriveBridgeMode.appsScript;
    final reportMonth = ref.watch(reportMonthProvider);
    final monthLabel = DateFormatter.formatMonthYear(reportMonth);
    final busy = _testing || _uploading;

    return Scaffold(
      appBar: AppBar(title: const Text('Google Drive & MCP')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Text(
                  'Mode Koneksi Google Drive (Hybrid MCP)',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: DriveBridgeMode.appsScript,
                      icon: Icon(Icons.add_to_drive_rounded, size: 18),
                      label: Text('Apps Script (Gratis)'),
                    ),
                    ButtonSegment(
                      value: DriveBridgeMode.mcpHttp,
                      icon: Icon(Icons.hub_outlined, size: 18),
                      label: Text('Remote MCP (HTTP)'),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) => setState(() {
                    _mode = s.first;
                    _statusMessage = null;
                    _discoveredTools = const [];
                  }),
                ),
                const SizedBox(height: 12),

                // Setup Guide Card
                Card(
                  color: colors.primaryContainer.withValues(alpha: 0.45),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              isAppsScript
                                  ? Icons.cloud_done_outlined
                                  : Icons.dns_outlined,
                              color: colors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isAppsScript
                                    ? 'Pasang Bridge MCP Gratis di Akun Google Anda (2 Menit)'
                                    : 'Hubungkan ke Remote MCP Server (Streamable HTTP)',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          isAppsScript
                              ? '1. Tekan "Salin Script MCP" di bawah lalu buka script.google.com → New Project.\n'
                                  '2. Tempel seluruh script & simpan. (Opsional: tambahkan Service "Drive API" agar .xlsx otomatis jadi Google Sheets).\n'
                                  '3. Klik Deploy → New deployment → Web app → Execute as: Me, Who has access: Anyone.\n'
                                  '4. Salin URL Web App (.../exec) lalu tempel di kolom URL di bawah ini.'
                              : '1. Jalankan server MCP Google Drive dengan transport Streamable HTTP / JSON-RPC 2.0 (mis. Docker/VPS atau n8n MCP Server Trigger).\n'
                                  '2. Masukkan URL endpoint MCP (mis. https://mcp.domainanda.com/mcp) dan Bearer Token jika perlu.\n'
                                  '3. Tekan "Simpan & Tes Koneksi MCP" untuk otomatis mendeteksi daftar tool (tools/list).',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        if (isAppsScript) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size(64, 44),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                  ),
                                  onPressed: _copyAppsScriptTemplate,
                                  icon: const Icon(Icons.copy_rounded, size: 18),
                                  label: const Text(
                                    'Salin Script MCP',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 2,
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(64, 44),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                  ),
                                  onPressed: _showScriptPreviewDialog,
                                  icon: const Icon(Icons.code_rounded, size: 18),
                                  label: const Text(
                                    'Lihat',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Configuration Form Card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _urlCtrl,
                          keyboardType: TextInputType.url,
                          decoration: InputDecoration(
                            labelText: isAppsScript
                                ? 'URL Web App Google Apps Script'
                                : 'URL Endpoint Remote MCP Server',
                            hintText: isAppsScript
                                ? 'https://script.google.com/macros/s/.../exec'
                                : 'https://mcp.server-anda.com/mcp',
                            prefixIcon: const Icon(Icons.link_rounded),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _tokenCtrl,
                          obscureText: _obscureToken,
                          decoration: InputDecoration(
                            labelText: isAppsScript
                                ? 'Secret Token (Opsional)'
                                : 'Bearer Token / API Key (Opsional)',
                            hintText: isAppsScript
                                ? 'Sama dengan SECRET_TOKEN di script'
                                : 'Bearer token server MCP',
                            prefixIcon: const Icon(Icons.key_rounded),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscureToken
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              onPressed: () => setState(
                                () => _obscureToken = !_obscureToken,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _folderNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Nama Folder Utama di Google Drive',
                            hintText: 'Si-Hemat',
                            helperText:
                                'Subfolder otomatis: Laporan-Excel, Laporan-Cashflow, Mutasi, Backup',
                            prefixIcon: Icon(Icons.folder_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _folderIdCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Google Drive Folder ID (Opsional)',
                            hintText: 'Kosongkan untuk pakai folder utama di atas',
                            prefixIcon: Icon(Icons.drive_folder_upload_outlined),
                          ),
                        ),
                        if (!isAppsScript) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: _uploadToolCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Nama Tool MCP Upload (Opsional)',
                              hintText: 'Otomatis dideteksi dari tools/list',
                              helperText:
                                  'Kosongkan agar Si-Hemat memilih otomatis tool upload dari server MCP.',
                              prefixIcon: Icon(Icons.build_outlined),
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _convertToSheets,
                          onChanged: (v) => setState(() => _convertToSheets = v),
                          title: const Text('Konversi Excel (.xlsx) ke Google Sheets'),
                          subtitle: const Text(
                            'Jika aktif & Drive API diaktifkan, laporan Excel langsung terbuka sebagai Google Sheets native (otomatis fallback ke .xlsx jika belum).',
                          ),
                        ),
                        if (_discoveredTools.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            'MCP Tools Terdeteksi (${_discoveredTools.length}):',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: _discoveredTools.map((t) {
                              final selected = _uploadToolCtrl.text.trim() == t.name;
                              return ChoiceChip(
                                label: Text(t.name),
                                selected: selected,
                                onSelected: isAppsScript
                                    ? null
                                    : (_) => setState(
                                          () => _uploadToolCtrl.text = t.name,
                                        ),
                              );
                            }).toList(),
                          ),
                        ],
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: busy ? null : _saveAndTest,
                          icon: _testing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.verified_outlined),
                          label: Text(
                            _testing
                                ? 'Menguji Koneksi MCP...'
                                : 'Simpan & Tes Koneksi MCP',
                          ),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton(
                          onPressed: busy ? null : _saveOnly,
                          child: const Text('Simpan Pengaturan'),
                        ),
                      ],
                    ),
                  ),
                ),

                // Status Feedback Card
                if (_statusMessage != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    color: (_statusIsError
                            ? AppTheme.expenseOf(context)
                            : AppTheme.incomeOf(context))
                        .withValues(alpha: 0.12),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                _statusIsError
                                    ? Icons.error_outline_rounded
                                    : Icons.check_circle_outline_rounded,
                                color: _statusIsError
                                    ? AppTheme.expenseOf(context)
                                    : AppTheme.incomeOf(context),
                              ),
                              const SizedBox(width: 10),
                              Expanded(child: Text(_statusMessage!)),
                            ],
                          ),
                          if (_lastUploadLink != null) ...[
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(64, 40),
                              ),
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: _lastUploadLink!),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Link Google Drive disalin ke clipboard!',
                                    ),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.link_rounded, size: 18),
                              label: const Text('Salin Link File Google Drive'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],

                // Quick Upload Actions Card
                const SizedBox(height: 16),
                Text(
                  'Aksi Cepat ke Google Drive ($monthLabel)',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_uploading) ...[
                          const LinearProgressIndicator(),
                          const SizedBox(height: 10),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(64, 48),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                onPressed: busy
                                    ? null
                                    : () => _quickUploadReport(asExcel: true),
                                icon: const Icon(
                                  Icons.grid_on_rounded,
                                  size: 18,
                                ),
                                label: const Text(
                                  'Excel / Sheets',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(64, 48),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                onPressed: busy
                                    ? null
                                    : () => _quickUploadReport(asExcel: false),
                                icon: const Icon(
                                  Icons.picture_as_pdf_outlined,
                                  size: 18,
                                ),
                                label: const Text(
                                  'PDF Cash Flow',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: busy ? null : _quickUploadCustomFile,
                          icon: const Icon(Icons.upload_file_rounded, size: 18),
                          label: const Text(
                            'Upload File PDF Mutasi / Dokumen Lainnya',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Recent Files in Google Drive
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'File Terbaru di Google Drive',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _loadingFiles ? null : _refreshDriveFiles,
                      icon: _loadingFiles
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Muat'),
                    ),
                  ],
                ),
                if (_recentFiles.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        'Ketuk "Muat" untuk melihat daftar laporan Excel, PDF Cash Flow, dan arsip mutasi yang sudah tersimpan di Google Drive Anda.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                else
                  Card(
                    child: Column(
                      children: [
                        for (var i = 0; i < _recentFiles.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          ListTile(
                            leading: Icon(
                              _recentFiles[i].mimeType.contains('pdf')
                                  ? Icons.picture_as_pdf_outlined
                                  : (_recentFiles[i]
                                              .mimeType
                                              .contains('spreadsheet') ||
                                          _recentFiles[i]
                                              .name
                                              .toLowerCase()
                                              .endsWith('.xlsx')
                                      ? Icons.table_chart_outlined
                                      : Icons.insert_drive_file_outlined),
                              color: colors.primary,
                            ),
                            title: Text(
                              _recentFiles[i].name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              _recentFiles[i].folderName ?? 'Google Drive',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: _recentFiles[i].webViewLink.isNotEmpty
                                ? IconButton(
                                    tooltip: 'Salin Link',
                                    icon: const Icon(Icons.copy_rounded, size: 18),
                                    onPressed: () {
                                      Clipboard.setData(
                                        ClipboardData(
                                          text: _recentFiles[i].webViewLink,
                                        ),
                                      );
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('Link Drive disalin!'),
                                        ),
                                      );
                                    },
                                  )
                                : null,
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
