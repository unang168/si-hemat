import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:si_hemat/features/google_drive/google_drive_models.dart';

/// Hybrid MCP (Model Context Protocol, JSON-RPC 2.0 over Streamable HTTP) client
/// supporting BOTH:
/// 1. **Google Apps Script MCP Bridge** (`script.google.com/macros/s/.../exec`)
///    with proper HTTP 302 -> GET redirect handling & query/body token auth.
/// 2. **Remote MCP Servers** (VPS/Docker/n8n Streamable HTTP MCP endpoints)
///    with `Mcp-Session-Id` negotiation, JSON + SSE (`text/event-stream`) response
///    decoding, `tools/list` auto-discovery, and dynamic argument schema mapping.
class McpDriveClient {
  McpDriveClient({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 25),
                receiveTimeout: const Duration(seconds: 120),
                sendTimeout: const Duration(seconds: 90),
              ),
            );

  final Dio _dio;
  int _rpcSeq = 1;

  static const String protocolVersion = '2025-03-26';

  static String normalizeEndpointUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return '';
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'https://$url';
    }
    return url;
  }

  /// Tests connectivity by running MCP `initialize` + `tools/list` and returns
  /// server metadata plus discovered MCP tools.
  Future<DriveConnectionTestResult> testAndDiscoverTools(
    DriveBridgeConfig config,
  ) async {
    final endpoint = _requireEndpoint(config);
    final session = await _openMcpSession(config, endpoint);
    final tools = await _listTools(config, endpoint, session.sessionId);

    final toolNames = tools.map((t) => t.name).join(', ');
    return DriveConnectionTestResult(
      serverName: session.serverName,
      serverVersion: session.serverVersion,
      tools: tools,
      message: tools.isEmpty
          ? 'Terhubung ke ${session.serverName} (${session.serverVersion}), namun belum ada tool yang terdeteksi.'
          : 'Terhubung ke ${session.serverName} (${session.serverVersion}) • ${tools.length} MCP tool aktif: $toolNames',
    );
  }

  /// Uploads binary file bytes (`.xlsx`, `.pdf`, `.csv`, `.sihemat`) to Google Drive
  /// via the configured Apps Script MCP bridge or Remote MCP Server.
  Future<DriveUploadResult> uploadFile({
    required DriveBridgeConfig config,
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? subfolder,
    bool? convertToSheets,
  }) async {
    final endpoint = _requireEndpoint(config);
    final session = await _openMcpSession(config, endpoint);
    final shouldConvert = convertToSheets ?? config.convertExcelToSheets;
    final b64 = base64Encode(bytes);

    String toolName = config.mcpUploadTool.trim();
    McpToolInfo? matchedTool;

    if (config.isAppsScript) {
      if (toolName.isEmpty) toolName = 'upload_file';
    } else {
      final tools = await _listTools(config, endpoint, session.sessionId);
      if (toolName.isNotEmpty) {
        matchedTool = tools.where((t) => t.name == toolName).firstOrNull;
      }
      matchedTool ??= pickBestUploadTool(tools);
      toolName = matchedTool?.name ?? (toolName.isNotEmpty ? toolName : 'upload_file');
    }

    final arguments = buildUploadArguments(
      tool: matchedTool,
      fileName: fileName,
      contentBase64: b64,
      mimeType: mimeType,
      folderName: config.folderName.trim().isEmpty ? 'Si-Hemat' : config.folderName.trim(),
      subfolder: subfolder,
      folderId: config.folderId.trim(),
      convertToSheets: shouldConvert,
    );

    final rpcResult = await _sendRpc(
      config: config,
      endpoint: endpoint,
      method: 'tools/call',
      params: {
        'name': toolName,
        'arguments': arguments,
      },
      sessionId: session.sessionId,
    );

    final toolPayload = _extractToolPayload(rpcResult);
    final rawText = toolPayload.text;
    final parsed = toolPayload.json;

    if (toolPayload.isError) {
      throw DriveBridgeException(
        rawText.isNotEmpty
            ? 'MCP tool "$toolName" mengembalikan error: $rawText'
            : 'Gagal mengunggah file melalui MCP tool "$toolName".',
      );
    }

    final effectiveFolder = (parsed?['folderPath'] ??
            parsed?['folderName'] ??
            [
              config.folderName.trim().isEmpty ? 'Si-Hemat' : config.folderName.trim(),
              if (subfolder != null && subfolder.trim().isNotEmpty) subfolder.trim(),
            ].join('/'))
        .toString();

    final uploadedName =
        (parsed?['fileName'] ?? parsed?['name'] ?? fileName).toString();
    final fileId = (parsed?['fileId'] ?? parsed?['id'] ?? '').toString();
    final webLink = (parsed?['webViewLink'] ??
            parsed?['url'] ??
            parsed?['link'] ??
            (fileId.isNotEmpty ? 'https://drive.google.com/file/d/$fileId/view' : ''))
        .toString();
    final isSheet = parsed?['isGoogleSheet'] == true ||
        (parsed?['mimeType']?.toString() ?? '')
            .contains('application/vnd.google-apps.spreadsheet');
    final msg = (parsed?['message']?.toString().trim().isNotEmpty == true)
        ? parsed!['message'].toString()
        : (rawText.isNotEmpty && parsed == null
            ? rawText
            : 'Berhasil upload "$uploadedName" ke Google Drive ($effectiveFolder).');

    return DriveUploadResult(
      fileId: fileId,
      fileName: uploadedName,
      mimeType: (parsed?['mimeType'] ?? mimeType).toString(),
      webViewLink: webLink,
      folderPath: effectiveFolder,
      isGoogleSheet: isSheet,
      message: msg,
    );
  }

  /// Lists recent files stored in the configured Si-Hemat Google Drive folder.
  Future<List<DriveFileEntry>> listFiles({
    required DriveBridgeConfig config,
    String? subfolder,
    int limit = 20,
  }) async {
    final endpoint = _requireEndpoint(config);
    final session = await _openMcpSession(config, endpoint);

    var toolName = 'list_files';
    if (config.isMcpHttp) {
      final tools = await _listTools(config, endpoint, session.sessionId);
      final found = pickBestListTool(tools);
      if (found != null) toolName = found.name;
    }

    final rpcResult = await _sendRpc(
      config: config,
      endpoint: endpoint,
      method: 'tools/call',
      params: {
        'name': toolName,
        'arguments': {
          'folderName':
              config.folderName.trim().isEmpty ? 'Si-Hemat' : config.folderName.trim(),
          if (subfolder != null && subfolder.trim().isNotEmpty)
            'subfolder': subfolder.trim(),
          if (config.folderId.trim().isNotEmpty)
            'folderId': config.folderId.trim(),
          'limit': limit,
        },
      },
      sessionId: session.sessionId,
    );

    final payload = _extractToolPayload(rpcResult);
    if (payload.isError) {
      throw DriveBridgeException(
        payload.text.isNotEmpty
            ? payload.text
            : 'Gagal memuat daftar file dari Google Drive.',
      );
    }

    final rawList = payload.json?['files'] ?? payload.json?['items'];
    if (rawList is! List) return const [];

    final entries = <DriveFileEntry>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final id = (item['id'] ?? item['fileId'] ?? '').toString();
      final name = (item['name'] ?? item['fileName'] ?? 'Dokumen').toString();
      final url = (item['webViewLink'] ??
              item['url'] ??
              (id.isNotEmpty ? 'https://drive.google.com/file/d/$id/view' : ''))
          .toString();
      entries.add(
        DriveFileEntry(
          id: id,
          name: name,
          mimeType: (item['mimeType'] ?? '').toString(),
          webViewLink: url,
          updatedAt: item['updatedAt']?.toString() ?? item['modifiedTime']?.toString(),
          sizeBytes: (item['sizeBytes'] is num)
              ? (item['sizeBytes'] as num).toInt()
              : int.tryParse(item['size']?.toString() ?? ''),
          folderName: item['folderName']?.toString(),
        ),
      );
    }
    return entries;
  }

  /// Auto-selects the most appropriate upload/create tool from an MCP server's `tools/list`.
  static McpToolInfo? pickBestUploadTool(List<McpToolInfo> tools) {
    if (tools.isEmpty) return null;
    const priorityKeywords = [
      'upload_file',
      'gdrive_upload',
      'drive_upload',
      'upload',
      'create_file',
      'save_file',
      'write_file',
      'create_spreadsheet',
    ];
    for (final kw in priorityKeywords) {
      for (final t in tools) {
        if (t.name.toLowerCase() == kw) return t;
      }
    }
    for (final kw in priorityKeywords) {
      for (final t in tools) {
        if (t.name.toLowerCase().contains(kw)) return t;
      }
    }
    return tools.first;
  }

  static McpToolInfo? pickBestListTool(List<McpToolInfo> tools) {
    const keywords = ['list_files', 'search_files', 'gdrive_list', 'list'];
    for (final kw in keywords) {
      for (final t in tools) {
        if (t.name.toLowerCase().contains(kw)) return t;
      }
    }
    return null;
  }

  /// Dynamically maps upload payload fields to match either Si-Hemat's Apps Script
  /// schema or any custom Remote MCP server's `inputSchema.properties`.
  static Map<String, dynamic> buildUploadArguments({
    McpToolInfo? tool,
    required String fileName,
    required String contentBase64,
    required String mimeType,
    required String folderName,
    String? subfolder,
    required String folderId,
    required bool convertToSheets,
  }) {
    final props = tool?.propertyNames ?? const <String>{};
    if (props.isEmpty) {
      return {
        'fileName': fileName,
        'contentBase64': contentBase64,
        'mimeType': mimeType,
        'folderName': folderName,
        if (subfolder != null && subfolder.trim().isNotEmpty)
          'subfolder': subfolder.trim(),
        if (folderId.isNotEmpty) 'folderId': folderId,
        'convertToSheets': convertToSheets,
      };
    }

    String pickKey(List<String> candidates, String fallback) {
      for (final c in candidates) {
        if (props.contains(c)) return c;
      }
      return fallback;
    }

    final args = <String, dynamic>{};
    args[pickKey(
      ['fileName', 'file_name', 'filename', 'name', 'title'],
      'fileName',
    )] = fileName;

    args[pickKey(
      [
        'contentBase64',
        'content_base64',
        'dataBase64',
        'base64',
        'fileContent',
        'content',
        'data',
      ],
      'contentBase64',
    )] = contentBase64;

    final mimeKey = pickKey(['mimeType', 'mime_type', 'contentType'], 'mimeType');
    if (props.contains(mimeKey) || props.isEmpty) {
      args[mimeKey] = mimeType;
    }

    if (folderId.isNotEmpty) {
      final fIdKey = pickKey(
        ['folderId', 'folder_id', 'parentId', 'parent_id', 'parentFolderId'],
        'folderId',
      );
      args[fIdKey] = folderId;
    }
    final fNameKey = pickKey(
      ['folderName', 'folder_name', 'folder', 'directory'],
      'folderName',
    );
    if (props.contains(fNameKey)) {
      args[fNameKey] = folderName;
    }
    if (subfolder != null && subfolder.trim().isNotEmpty) {
      final subKey = pickKey(['subfolder', 'sub_folder', 'path'], 'subfolder');
      if (props.contains(subKey)) {
        args[subKey] = subfolder.trim();
      }
    }
    final convKey = pickKey(
      ['convertToSheets', 'convert_to_sheets', 'convert'],
      'convertToSheets',
    );
    if (props.contains(convKey)) {
      args[convKey] = convertToSheets;
    }

    return args;
  }

  /// Parses an MCP Streamable HTTP body that may be plain JSON OR SSE (`data: {...}`).
  static Map<String, dynamic> decodeMcpResponseBody(dynamic rawData) {
    if (rawData is Map<String, dynamic>) return rawData;
    if (rawData is Map) return Map<String, dynamic>.from(rawData);

    final text = rawData?.toString().trim() ?? '';
    if (text.isEmpty) {
      throw const DriveBridgeException(
        'Server Google Drive / MCP mengembalikan respons kosong.',
      );
    }

    if (text.startsWith('{')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {}
    }

    // Parse SSE (`text/event-stream`) frames emitted by Streamable HTTP MCP servers
    Map<String, dynamic>? lastJson;
    for (final rawLine in const LineSplitter().convert(text)) {
      final line = rawLine.trim();
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      try {
        final decoded = jsonDecode(payload);
        if (decoded is Map<String, dynamic>) {
          lastJson = decoded;
          if (decoded.containsKey('result') || decoded.containsKey('error')) {
            return decoded;
          }
        }
      } catch (_) {}
    }
    if (lastJson != null) return lastJson;

    if (text.toLowerCase().contains('<html') ||
        text.toLowerCase().contains('accounts.google.com')) {
      throw const DriveBridgeException(
        'Endpoint mengembalikan halaman login HTML (bukan JSON MCP). '
        'Pada Google Apps Script, pastikan akses Deploy disetel ke "Anyone" (Siapa saja).',
      );
    }

    throw const DriveBridgeException(
      'Format respons endpoint Google Drive / MCP tidak dikenali (bukan JSON-RPC valid).',
    );
  }

  // ---------------------------------------------------------------------------
  // Internal RPC Transport (Handles Apps Script 302 Redirects & MCP Sessions)
  // ---------------------------------------------------------------------------

  String _requireEndpoint(DriveBridgeConfig config) {
    final normalized = normalizeEndpointUrl(config.endpointUrl);
    if (normalized.isEmpty) {
      throw const DriveBridgeException(
        'URL Google Drive / MCP belum diisi. Buka Pengaturan Google Drive & MCP terlebih dahulu.',
      );
    }
    return normalized;
  }

  Future<({String? sessionId, String serverName, String serverVersion})>
      _openMcpSession(DriveBridgeConfig config, String endpoint) async {
    final init = await _sendRpcRaw(
      config: config,
      endpoint: endpoint,
      method: 'initialize',
      params: {
        'protocolVersion': protocolVersion,
        'capabilities': const <String, dynamic>{},
        'clientInfo': const {
          'name': 'si-hemat-android',
          'version': '1.4.0',
        },
      },
    );

    final result = init.rpc['result'];
    var serverName = 'Google Drive MCP';
    var serverVersion = '1.0';
    if (result is Map) {
      final info = result['serverInfo'];
      if (info is Map) {
        if (info['name'] is String && (info['name'] as String).isNotEmpty) {
          serverName = info['name'] as String;
        }
        if (info['version'] is String && (info['version'] as String).isNotEmpty) {
          serverVersion = info['version'] as String;
        }
      }
    }

    // Best-effort MCP handshake notification for strict Streamable HTTP servers
    if (config.isMcpHttp) {
      try {
        await _sendRpcRaw(
          config: config,
          endpoint: endpoint,
          method: 'notifications/initialized',
          params: const {},
          sessionId: init.sessionId,
          isNotification: true,
        );
      } catch (_) {}
    }

    return (
      sessionId: init.sessionId,
      serverName: serverName,
      serverVersion: serverVersion,
    );
  }

  Future<List<McpToolInfo>> _listTools(
    DriveBridgeConfig config,
    String endpoint,
    String? sessionId,
  ) async {
    final res = await _sendRpc(
      config: config,
      endpoint: endpoint,
      method: 'tools/list',
      params: const {},
      sessionId: sessionId,
    );
    final rawTools = res['tools'];
    if (rawTools is! List) return const [];

    final out = <McpToolInfo>[];
    for (final item in rawTools) {
      if (item is! Map) continue;
      final name = item['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final desc = item['description']?.toString().trim() ?? '';
      final schema = item['inputSchema'] is Map
          ? Map<String, dynamic>.from(item['inputSchema'] as Map)
          : const <String, dynamic>{};
      out.add(
        McpToolInfo(name: name, description: desc, inputSchema: schema),
      );
    }
    return out;
  }

  Future<Map<String, dynamic>> _sendRpc({
    required DriveBridgeConfig config,
    required String endpoint,
    required String method,
    required Map<String, dynamic> params,
    String? sessionId,
  }) async {
    final raw = await _sendRpcRaw(
      config: config,
      endpoint: endpoint,
      method: method,
      params: params,
      sessionId: sessionId,
    );
    final err = raw.rpc['error'];
    if (err is Map) {
      final msg = err['message']?.toString() ?? 'Unknown MCP error';
      throw DriveBridgeException('MCP error ($method): $msg');
    }
    final result = raw.rpc['result'];
    if (result is Map<String, dynamic>) return result;
    if (result is Map) return Map<String, dynamic>.from(result);
    return const {};
  }

  Future<({Map<String, dynamic> rpc, String? sessionId})> _sendRpcRaw({
    required DriveBridgeConfig config,
    required String endpoint,
    required String method,
    required Map<String, dynamic> params,
    String? sessionId,
    bool isNotification = false,
  }) async {
    final token = config.authToken.trim();
    final targetUri = _appendAppsScriptTokenIfNeeded(endpoint, config, token);
    final payload = <String, dynamic>{
      'jsonrpc': '2.0',
      if (!isNotification) 'id': _rpcSeq++,
      'method': method,
      'params': params,
      if (config.isAppsScript && token.isNotEmpty) '_auth_token': token,
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json, text/event-stream',
      if (config.isMcpHttp && token.isNotEmpty)
        'Authorization': 'Bearer $token',
      if (sessionId != null && sessionId.isNotEmpty)
        'Mcp-Session-Id': sessionId,
    };

    try {
      // Google Apps Script responds to POST with 302 redirect to a GET echo URL;
      // handle redirects explicitly so Dio never re-POSTs or loses the JSON body.
      final response = await _dio.post<String>(
        targetUri,
        data: jsonEncode(payload),
        options: Options(
          headers: headers,
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 500,
        ),
      );

      final capturedSession =
          response.headers.value('mcp-session-id') ?? sessionId;
      final status = response.statusCode ?? 0;

      if (status == 202 || (isNotification && status >= 200 && status < 300)) {
        return (rpc: const <String, dynamic>{}, sessionId: capturedSession);
      }

      if (status == 301 ||
          status == 302 ||
          status == 303 ||
          status == 307 ||
          status == 308) {
        final location = response.headers.value('location');
        if (location == null || location.isEmpty) {
          throw DriveBridgeException(
            'Server redirect (HTTP $status) tanpa header Location.',
            statusCode: status,
          );
        }
        final resolvedUrl = Uri.parse(targetUri).resolve(location).toString();
        final followResp = await _dio.get<String>(
          resolvedUrl,
          options: Options(
            headers: const {'Accept': 'application/json, text/event-stream'},
            responseType: ResponseType.plain,
            validateStatus: (s) => s != null && s < 500,
          ),
        );
        final fStatus = followResp.statusCode ?? 0;
        if (fStatus >= 400) {
          throw DriveBridgeException(
            'Gagal membaca respons Google Drive (HTTP $fStatus).',
            statusCode: fStatus,
          );
        }
        final decoded = decodeMcpResponseBody(followResp.data);
        return (rpc: decoded, sessionId: capturedSession);
      }

      if (status == 401 || status == 403) {
        throw DriveBridgeException(
          'Akses Google Drive / MCP ditolak (HTTP $status). Periksa Token / izin akses endpoint Anda.',
          statusCode: status,
        );
      }
      if (status == 404) {
        throw DriveBridgeException(
          'Endpoint Google Drive / MCP tidak ditemukan (HTTP 404). Cek kembali URL Anda.',
          statusCode: status,
        );
      }
      if (status >= 400) {
        throw DriveBridgeException(
          'Server Google Drive / MCP menolak permintaan (HTTP $status).',
          statusCode: status,
        );
      }

      final decoded = decodeMcpResponseBody(response.data);
      return (rpc: decoded, sessionId: capturedSession);
    } on DriveBridgeException {
      rethrow;
    } on DioException catch (e) {
      throw _mapDioError(e, endpoint);
    }
  }

  String _appendAppsScriptTokenIfNeeded(
    String endpoint,
    DriveBridgeConfig config,
    String token,
  ) {
    if (!config.isAppsScript || token.isEmpty) return endpoint;
    final uri = Uri.tryParse(endpoint);
    if (uri == null) return endpoint;
    final nextQuery = Map<String, String>.from(uri.queryParameters);
    nextQuery.putIfAbsent('token', () => token);
    return uri.replace(queryParameters: nextQuery).toString();
  }

  ({bool isError, String text, Map<String, dynamic>? json}) _extractToolPayload(
    Map<String, dynamic> rpcResult,
  ) {
    final isError = rpcResult['isError'] == true;
    final content = rpcResult['content'];
    final parts = <String>[];
    if (content is List) {
      for (final block in content) {
        if (block is Map && block['text'] is String) {
          parts.add(block['text'] as String);
        }
      }
    }
    final combined = parts.join('\n').trim();
    Map<String, dynamic>? parsedJson;
    if (combined.startsWith('{')) {
      try {
        final decoded = jsonDecode(combined);
        if (decoded is Map<String, dynamic>) parsedJson = decoded;
      } catch (_) {}
    } else if (rpcResult.containsKey('fileId') ||
        rpcResult.containsKey('files')) {
      parsedJson = rpcResult;
    }
    return (isError: isError, text: combined, json: parsedJson);
  }

  DriveBridgeException _mapDioError(DioException e, String endpoint) {
    final code = e.response?.statusCode;
    if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout) {
      if (endpoint.contains('localhost') || endpoint.contains('127.0.0.1')) {
        return const DriveBridgeException(
          'Tidak dapat terhubung ke localhost dari HP. Gunakan IP LAN server atau domain HTTPS / URL Google Apps Script.',
        );
      }
      return DriveBridgeException(
        'Tidak dapat terhubung ke server Google Drive / MCP ($endpoint). Pastikan koneksi internet/server aktif.',
      );
    }
    if (e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return const DriveBridgeException(
        'Upload ke Google Drive memakan waktu terlalu lama (timeout). Coba ulangi saat jaringan stabil.',
      );
    }
    return DriveBridgeException(
      'Gagal menghubungi Google Drive / MCP${code != null ? ' (HTTP $code)' : ''}.',
      statusCode: code,
    );
  }
}
