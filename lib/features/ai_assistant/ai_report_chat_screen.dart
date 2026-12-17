import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:si_hemat/app/providers.dart';
import 'package:si_hemat/app/theme/app_theme.dart';
import 'package:si_hemat/core/utils/date_formatter.dart';
import 'package:si_hemat/features/ai_assistant/voice_input_service.dart';

class AiReportChatScreen extends ConsumerStatefulWidget {
  const AiReportChatScreen({
    super.key,
    this.initialPrompt,
  });

  final String? initialPrompt;

  @override
  ConsumerState<AiReportChatScreen> createState() => _AiReportChatScreenState();
}

class _AiReportChatScreenState extends ConsumerState<AiReportChatScreen> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  late final VoiceInputController _voice;
  VoiceInputStatus _voiceStatus = VoiceInputStatus.idle;
  String _voicePrefix = '';
  bool _sending = false;
  bool _uploadingDrive = false;
  String? _error;

  static const List<String> _quickPrompts = [
    'Buat evaluasi keuangan keluarga bulan ini dan beri 3 saran hemat praktis.',
    'Analisa cash flow bulan ini lalu generate laporan Excel & upload ke Google Drive.',
    'Buatkan analisa cash flow PDF bulan ini dan upload ke Google Drive.',
    'Apakah anggaran bulan ini masih aman atau ada yang over budget?',
    'Bandingkan pengeluaran bulan ini dengan bulan lalu.',
  ];

  @override
  void initState() {
    super.initState();
    _voice = VoiceInputController(
      onStatusChanged: (status) {
        if (!mounted) return;
        if (status == VoiceInputStatus.idle) {
          ref.read(suppressAutoLockProvider.notifier).setSuppressed(false);
        }
        setState(() => _voiceStatus = status);
      },
      onPartialResult: (partial) {
        if (!mounted) return;
        final merged = VoiceInputController.mergeTranscript(_voicePrefix, partial);
        _inputCtrl.value = TextEditingValue(
          text: merged,
          selection: TextSelection.collapsed(offset: merged.length),
        );
      },
      onFinalResult: (spoken) {
        if (!mounted) return;
        final merged = VoiceInputController.mergeTranscript(_voicePrefix, spoken);
        _inputCtrl.value = TextEditingValue(
          text: merged,
          selection: TextSelection.collapsed(offset: merged.length),
        );
      },
      onError: (msg) {
        if (!mounted) return;
        ref.read(suppressAutoLockProvider.notifier).setSuppressed(false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      },
    );
    if (widget.initialPrompt != null && widget.initialPrompt!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _sendQuestion(widget.initialPrompt!);
      });
    }
  }

  @override
  void dispose() {
    _voice.cancelListening();
    _voice.dispose();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggleVoice() async {
    if (_voice.isActive) {
      await _voice.stopListening();
      return;
    }
    _voicePrefix = _inputCtrl.text;
    ref.read(suppressAutoLockProvider.notifier).setSuppressed(true);
    final mode = await _voice.startListening(locale: 'id-ID');
    if (mode != 'dialog' && mounted) {
      ref.read(suppressAutoLockProvider.notifier).setSuppressed(false);
    }
  }

  Future<void> _sendQuestion(String rawText) async {
    if (_voice.isActive) {
      await _voice.stopListening();
    }
    final text = rawText.trim();
    final family = ref.read(activeFamilyProvider).value;
    if (text.isEmpty || family == null || _sending) return;

    _inputCtrl.clear();
    setState(() {
      _sending = true;
      _error = null;
    });

    try {
      final month = ref.read(reportMonthProvider);
      final scope = ref.read(scopeFilterProvider);
      await ref.read(aiFinanceServiceProvider).askFinancialQuestion(
            familyId: family.id,
            question: text,
            month: month,
            visibilityFilter: scope,
            googleDriveService: ref.read(googleDriveServiceProvider),
          );
      _scrollToBottom();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _uploadAnalysisToDrive({
    required String analysisText,
    required bool asExcel,
  }) async {
    final family = ref.read(activeFamilyProvider).value;
    if (family == null || _uploadingDrive) return;

    final drive = ref.read(googleDriveServiceProvider);
    final cfg = await drive.loadConfig();
    if (!cfg.isConfigured) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Google Drive & MCP belum diatur. Buka pengaturan untuk setup 2 menit.',
          ),
          action: SnackBarAction(
            label: 'Atur',
            onPressed: () => context.push('/drive-settings'),
          ),
        ),
      );
      return;
    }

    setState(() => _uploadingDrive = true);
    try {
      final month = ref.read(reportMonthProvider);
      final scope = ref.read(scopeFilterProvider);
      final res = asExcel
          ? await drive.uploadMonthlyExcelReport(
              familyId: family.id,
              month: month,
              visibilityFilter: scope,
              aiAnalysisText: analysisText,
            )
          : await drive.uploadMonthlyPdfReport(
              familyId: family.id,
              month: month,
              visibilityFilter: scope,
              aiAnalysisText: analysisText,
            );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text(res.message),
          action: res.webViewLink.isNotEmpty
              ? SnackBarAction(
                  label: 'Salin Link',
                  onPressed: () => Clipboard.setData(
                    ClipboardData(text: res.webViewLink),
                  ),
                )
              : null,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal upload ke Google Drive: $e')),
      );
    } finally {
      if (mounted) setState(() => _uploadingDrive = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final month = ref.watch(reportMonthProvider);
    final configAsync = ref.watch(aiConfigProvider);
    final messagesAsync = ref.watch(aiChatMessagesProvider);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Asisten AI Keuangan'),
            Text(
              'Konteks: ${DateFormatter.formatMonthYear(month)}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Google Drive & MCP',
            icon: const Icon(Icons.add_to_drive_rounded),
            onPressed: () => context.push('/drive-settings'),
          ),
          IconButton(
            tooltip: 'Bersihkan Riwayat Chat',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () =>
                ref.read(databaseProvider).clearAiChatMessages(),
          ),
          IconButton(
            tooltip: 'Pengaturan AI',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push('/ai-settings'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (configAsync.value?.isConfigured == false)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Card(
                color: AppTheme.warningColor.withValues(alpha: 0.14),
                child: ListTile(
                  dense: true,
                  leading: const Icon(
                    Icons.key_off_rounded,
                    color: AppTheme.warningColor,
                  ),
                  title: const Text('Pengaturan AI belum dikonfigurasi'),
                  trailing: TextButton(
                    onPressed: () => context.push('/ai-settings'),
                    child: const Text('Atur'),
                  ),
                ),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Card(
                color: AppTheme.expenseColor.withValues(alpha: 0.12),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: AppTheme.expenseColor),
                  ),
                ),
              ),
            ),
          Expanded(
            child: messagesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
              data: (messages) {
                if (messages.isEmpty) {
                  return ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      const SizedBox(height: 16),
                      Center(
                        child: CircleAvatar(
                          radius: 32,
                          backgroundColor: colors.primaryContainer,
                          foregroundColor: colors.onPrimaryContainer,
                          child: const Icon(
                            Icons.auto_awesome_rounded,
                            size: 30,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Tanya Kondisi Keuangan Keluarga',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Jawaban dihitung dari angka pasti database SQLite Anda — AI hanya membantu menjelaskan dan memberi saran hemat.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 20),
                      ..._quickPrompts.map(
                        (prompt) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: OutlinedButton(
                            onPressed:
                                _sending ? null : () => _sendQuestion(prompt),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(prompt, textAlign: TextAlign.center),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                }

                return ListView.builder(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.all(16),
                  itemCount: messages.length + (_sending ? 1 : 0),
                  itemBuilder: (ctx, i) {
                    if (i == messages.length) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 10),
                            Text('Si-Hemat AI sedang menganalisis laporan...'),
                          ],
                        ),
                      );
                    }
                    final msg = messages[i];
                    final isUser = msg.role == 'user';
                    return Align(
                      alignment: isUser
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(ctx).size.width * 0.86,
                        ),
                        decoration: BoxDecoration(
                          color: isUser
                              ? colors.primary
                              : colors.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SelectableText(
                              msg.content,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: isUser
                                    ? colors.onPrimary
                                    : colors.onSurface,
                              ),
                            ),
                            if (!isUser) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: const Icon(
                                      Icons.grid_on_rounded,
                                      size: 15,
                                    ),
                                    label: Text(
                                      _uploadingDrive
                                          ? 'Mengunggah...'
                                          : 'Excel -> Drive',
                                    ),
                                    onPressed: _uploadingDrive
                                        ? null
                                        : () => _uploadAnalysisToDrive(
                                              analysisText: msg.content,
                                              asExcel: true,
                                            ),
                                  ),
                                  ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: const Icon(
                                      Icons.picture_as_pdf_outlined,
                                      size: 15,
                                    ),
                                    label: const Text('PDF -> Drive'),
                                    onPressed: _uploadingDrive
                                        ? null
                                        : () => _uploadAnalysisToDrive(
                                              analysisText: msg.content,
                                              asExcel: false,
                                            ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_voiceStatus != VoiceInputStatus.idle)
                  Container(
                    width: double.infinity,
                    color: AppTheme.expenseColor.withValues(alpha: 0.12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.graphic_eq_rounded,
                          size: 16,
                          color: AppTheme.expenseColor,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _voiceStatus == VoiceInputStatus.processing
                                ? 'Memproses suara...'
                                : 'Mendengarkan (Bahasa Indonesia)... silakan bicara.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: AppTheme.expenseColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _inputCtrl,
                          textInputAction: TextInputAction.send,
                          onSubmitted: _sendQuestion,
                          decoration: const InputDecoration(
                            hintText: 'Ketik atau bicara tanya laporan...',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filledTonal(
                        tooltip: _voiceStatus != VoiceInputStatus.idle
                            ? 'Hentikan rekaman suara'
                            : 'Tanya dengan suara',
                        style: _voiceStatus != VoiceInputStatus.idle
                            ? IconButton.styleFrom(
                                backgroundColor: AppTheme.expenseColor
                                    .withValues(alpha: 0.18),
                                foregroundColor: AppTheme.expenseColor,
                              )
                            : null,
                        onPressed: _sending ? null : _toggleVoice,
                        icon: Icon(
                          _voiceStatus != VoiceInputStatus.idle
                              ? Icons.stop_rounded
                              : Icons.mic_rounded,
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filled(
                        onPressed: _sending
                            ? null
                            : () => _sendQuestion(_inputCtrl.text),
                        icon: const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
