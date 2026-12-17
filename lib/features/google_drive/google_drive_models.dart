class DriveBridgeMode {
  DriveBridgeMode._();

  /// Serverless Google Apps Script Web App speaking MCP JSON-RPC 2.0 (free, zero VPS, zero GCP Console).
  static const String appsScript = 'apps_script';

  /// External Remote MCP Server over Streamable HTTP / JSON-RPC 2.0 (VPS, Docker, n8n MCP, etc.).
  static const String mcpHttp = 'mcp_http';
}

class DriveBridgeException implements Exception {
  const DriveBridgeException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class DriveBridgeConfig {
  const DriveBridgeConfig({
    required this.mode,
    required this.endpointUrl,
    required this.authToken,
    required this.folderName,
    required this.folderId,
    required this.mcpUploadTool,
    required this.convertExcelToSheets,
  });

  final String mode;
  final String endpointUrl;
  final String authToken;
  final String folderName;
  final String folderId;
  final String mcpUploadTool;
  final bool convertExcelToSheets;

  bool get isAppsScript => mode != DriveBridgeMode.mcpHttp;
  bool get isMcpHttp => mode == DriveBridgeMode.mcpHttp;
  bool get isConfigured => endpointUrl.trim().isNotEmpty;

  String get modeLabel => isMcpHttp
      ? 'Remote MCP Server (HTTP)'
      : 'Google Apps Script (MCP Gratis)';

  DriveBridgeConfig copyWith({
    String? mode,
    String? endpointUrl,
    String? authToken,
    String? folderName,
    String? folderId,
    String? mcpUploadTool,
    bool? convertExcelToSheets,
  }) {
    return DriveBridgeConfig(
      mode: mode ?? this.mode,
      endpointUrl: endpointUrl ?? this.endpointUrl,
      authToken: authToken ?? this.authToken,
      folderName: folderName ?? this.folderName,
      folderId: folderId ?? this.folderId,
      mcpUploadTool: mcpUploadTool ?? this.mcpUploadTool,
      convertExcelToSheets: convertExcelToSheets ?? this.convertExcelToSheets,
    );
  }
}

class McpToolInfo {
  const McpToolInfo({
    required this.name,
    required this.description,
    this.inputSchema = const {},
  });

  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;

  Set<String> get propertyNames {
    final props = inputSchema['properties'];
    if (props is Map) {
      return props.keys.map((k) => k.toString()).toSet();
    }
    return const {};
  }
}

class DriveConnectionTestResult {
  const DriveConnectionTestResult({
    required this.serverName,
    required this.serverVersion,
    required this.tools,
    required this.message,
  });

  final String serverName;
  final String serverVersion;
  final List<McpToolInfo> tools;
  final String message;
}

class DriveUploadResult {
  const DriveUploadResult({
    required this.fileId,
    required this.fileName,
    required this.mimeType,
    required this.webViewLink,
    required this.folderPath,
    required this.isGoogleSheet,
    required this.message,
  });

  final String fileId;
  final String fileName;
  final String mimeType;
  final String webViewLink;
  final String folderPath;
  final bool isGoogleSheet;
  final String message;
}

class DriveFileEntry {
  const DriveFileEntry({
    required this.id,
    required this.name,
    required this.mimeType,
    required this.webViewLink,
    this.updatedAt,
    this.sizeBytes,
    this.folderName,
  });

  final String id;
  final String name;
  final String mimeType;
  final String webViewLink;
  final String? updatedAt;
  final int? sizeBytes;
  final String? folderName;
}

/// Ready-to-deploy Google Apps Script implementing a lightweight MCP JSON-RPC 2.0
/// bridge directly on the user's personal Google Drive (free, no VPS, no GCP OAuth setup).
class GoogleAppsScriptTemplate {
  const GoogleAppsScriptTemplate._();

  static const String source = r'''
/**
 * Si-Hemat Google Drive MCP Bridge (v1.4)
 * ---------------------------------------
 * Cara Pasang (2 menit, 100% gratis, tanpa VPS & tanpa Google Cloud Console):
 * 1. Buka https://script.google.com -> klik "New project" -> beri nama "Si-Hemat Drive MCP".
 * 2. Hapus isi awal, tempel seluruh kode ini, lalu simpan (Ctrl+S).
 * 3. (Opsional) Isi SECRET_TOKEN di bawah jika ingin menambah kunci keamanan.
 * 4. (Opsional) Jika ingin file .xlsx otomatis dikonversi menjadi Google Sheets native,
 *    klik "+" di menu "Services" kiri -> tambahkan "Drive API" (v3). Tanpa itu, file .xlsx
 *    tetap tersimpan rapi di Google Drive dan bisa langsung dibuka di Google Sheets.
 * 5. Klik "Deploy" -> "New deployment" -> pilih Type "Web app":
 *    - Execute as: Me (akun Google Anda)
 *    - Who has access: Anyone
 * 6. Klik Deploy -> Authorize -> salin URL Web App (.../exec) lalu tempel di Si-Hemat!
 */

const SECRET_TOKEN = ''; // Opsional: isi mis. 'rahasia-keluarga-123' lalu masukkan juga di Si-Hemat
const DEFAULT_ROOT_FOLDER = 'Si-Hemat';

function doGet(e) {
  return jsonOut({
    ok: true,
    server: 'si-hemat-gdrive-mcp',
    version: '1.4.0',
    message: 'Si-Hemat Google Drive MCP Bridge aktif! Gunakan POST JSON-RPC 2.0 dari aplikasi Si-Hemat.'
  });
}

function doPost(e) {
  try {
    const raw = (e && e.postData && e.postData.contents) ? e.postData.contents : '{}';
    const body = JSON.parse(raw);

    // Validasi token opsional (mendukung query ?token=... atau body._auth_token)
    if (SECRET_TOKEN) {
      const qToken = (e && e.parameter && e.parameter.token) ? String(e.parameter.token) : '';
      const bToken = body._auth_token ? String(body._auth_token) : '';
      if (qToken !== SECRET_TOKEN && bToken !== SECRET_TOKEN) {
        return jsonOut({
          jsonrpc: '2.0',
          id: body.id || null,
          error: { code: -32001, message: 'Unauthorized: Token tidak cocok.' }
        });
      }
    }

    // Standard MCP JSON-RPC 2.0
    if (body.jsonrpc === '2.0' || body.method) {
      return jsonOut(handleMcpRpc(body));
    }

    // Fallback REST action
    if (body.action === 'ping') {
      return jsonOut({ ok: true, server: 'si-hemat-gdrive-mcp', version: '1.4.0' });
    }
    if (body.action === 'upload') {
      return jsonOut({ ok: true, result: uploadFileToDrive(body) });
    }
    if (body.action === 'list') {
      return jsonOut({ ok: true, result: listDriveFiles(body) });
    }
    return jsonOut({ ok: false, error: 'Unsupported action.' });
  } catch (err) {
    return jsonOut({
      jsonrpc: '2.0',
      id: null,
      error: { code: -32000, message: String(err && err.message ? err.message : err) }
    });
  }
}

function handleMcpRpc(req) {
  const id = req.id !== undefined ? req.id : null;
  const method = req.method || '';
  const params = req.params || {};

  if (method === 'initialize') {
    return {
      jsonrpc: '2.0',
      id: id,
      result: {
        protocolVersion: '2025-03-26',
        capabilities: { tools: {} },
        serverInfo: { name: 'si-hemat-gdrive-mcp', version: '1.4.0' }
      }
    };
  }

  if (method === 'notifications/initialized' || method === 'ping') {
    return { jsonrpc: '2.0', id: id, result: {} };
  }

  if (method === 'tools/list') {
    return {
      jsonrpc: '2.0',
      id: id,
      result: {
        tools: [
          {
            name: 'upload_file',
            description: 'Upload file Excel (.xlsx), PDF (mutasi/analisa cash flow), CSV, atau backup ke Google Drive.',
            inputSchema: {
              type: 'object',
              properties: {
                fileName: { type: 'string' },
                contentBase64: { type: 'string' },
                mimeType: { type: 'string' },
                folderName: { type: 'string' },
                subfolder: { type: 'string' },
                folderId: { type: 'string' },
                convertToSheets: { type: 'boolean' }
              },
              required: ['fileName', 'contentBase64']
            }
          },
          {
            name: 'list_files',
            description: 'Menampilkan daftar file terbaru di folder Si-Hemat pada Google Drive.',
            inputSchema: {
              type: 'object',
              properties: {
                folderName: { type: 'string' },
                subfolder: { type: 'string' },
                folderId: { type: 'string' },
                limit: { type: 'integer' }
              }
            }
          },
          {
            name: 'create_folder',
            description: 'Membuat atau memastikan folder/subfolder tujuan di Google Drive.',
            inputSchema: {
              type: 'object',
              properties: {
                folderName: { type: 'string' },
                subfolder: { type: 'string' },
                folderId: { type: 'string' }
              }
            }
          }
        ]
      }
    };
  }

  if (method === 'tools/call') {
    const toolName = params.name || '';
    const args = params.arguments || {};
    let payload;
    if (toolName === 'upload_file') {
      payload = uploadFileToDrive(args);
    } else if (toolName === 'list_files') {
      payload = listDriveFiles(args);
    } else if (toolName === 'create_folder') {
      const target = resolveTargetFolder(args.folderId, args.folderName, args.subfolder);
      payload = { folderId: target.folder.getId(), folderPath: target.path };
    } else {
      return {
        jsonrpc: '2.0',
        id: id,
        error: { code: -32601, message: 'Tool tidak ditemukan: ' + toolName }
      };
    }
    return {
      jsonrpc: '2.0',
      id: id,
      result: {
        isError: false,
        content: [{ type: 'text', text: JSON.stringify(payload) }]
      }
    };
  }

  return {
    jsonrpc: '2.0',
    id: id,
    error: { code: -32601, message: 'Method tidak dikenal: ' + method }
  };
}

function resolveTargetFolder(folderId, folderName, subfolder) {
  let root;
  let path;
  if (folderId && String(folderId).trim()) {
    root = DriveApp.getFolderById(String(folderId).trim());
    path = root.getName();
  } else {
    const name = (folderName && String(folderName).trim()) ? String(folderName).trim() : DEFAULT_ROOT_FOLDER;
    root = getOrCreateChildFolder(DriveApp.getRootFolder(), name);
    path = name;
  }

  if (subfolder && String(subfolder).trim()) {
    const sub = String(subfolder).trim();
    const child = getOrCreateChildFolder(root, sub);
    return { folder: child, path: path + '/' + sub };
  }
  return { folder: root, path: path };
}

function getOrCreateChildFolder(parent, name) {
  const it = parent.getFoldersByName(name);
  if (it.hasNext()) return it.next();
  return parent.createFolder(name);
}

function uploadFileToDrive(args) {
  const fileName = String(args.fileName || args.name || ('si_hemat_' + Date.now() + '.pdf'));
  const mimeType = String(args.mimeType || 'application/octet-stream');
  const b64 = String(args.contentBase64 || args.content || '');
  const convertToSheets = Boolean(args.convertToSheets);

  const bytes = Utilities.base64Decode(b64);
  const blob = Utilities.newBlob(bytes, mimeType, fileName);
  const target = resolveTargetFolder(args.folderId, args.folderName, args.subfolder);

  const isExcel = mimeType.indexOf('spreadsheetml') !== -1 || fileName.toLowerCase().endsWith('.xlsx');

  // Jika convertToSheets aktif DAN Advanced Drive API (v3/v2) diaktifkan di Apps Script,
  // langsung konversi .xlsx menjadi Google Sheets native!
  if (convertToSheets && isExcel && typeof Drive !== 'undefined' && Drive.Files) {
    try {
      const sheetName = fileName.replace(/\.xlsx$/i, '');
      if (typeof Drive.Files.create === 'function') {
        const created = Drive.Files.create(
          { name: sheetName, mimeType: 'application/vnd.google-apps.spreadsheet', parents: [target.folder.getId()] },
          blob
        );
        return {
          fileId: created.id,
          fileName: sheetName,
          mimeType: 'application/vnd.google-apps.spreadsheet',
          webViewLink: 'https://docs.google.com/spreadsheets/d/' + created.id + '/edit',
          folderPath: target.path,
          isGoogleSheet: true,
          message: 'Berhasil membuat Google Sheets "' + sheetName + '" di folder ' + target.path
        };
      }
      if (typeof Drive.Files.insert === 'function') {
        const created = Drive.Files.insert(
          { title: sheetName, mimeType: 'application/vnd.google-apps.spreadsheet', parents: [{ id: target.folder.getId() }] },
          blob,
          { convert: true }
        );
        return {
          fileId: created.id,
          fileName: sheetName,
          mimeType: 'application/vnd.google-apps.spreadsheet',
          webViewLink: 'https://docs.google.com/spreadsheets/d/' + created.id + '/edit',
          folderPath: target.path,
          isGoogleSheet: true,
          message: 'Berhasil membuat Google Sheets "' + sheetName + '" di folder ' + target.path
        };
      }
    } catch (_) {
      // Fallback aman ke DriveApp.createFile (.xlsx asli) jika Drive Advanced Service belum aktif
    }
  }

  const file = target.folder.createFile(blob);
  return {
    fileId: file.getId(),
    fileName: file.getName(),
    mimeType: file.getMimeType(),
    webViewLink: file.getUrl(),
    folderPath: target.path,
    isGoogleSheet: false,
    message: 'Berhasil upload "' + file.getName() + '" ke Google Drive (' + target.path + ')'
  };
}

function listDriveFiles(args) {
  const target = resolveTargetFolder(args.folderId, args.folderName, args.subfolder);
  const limit = Math.min(Math.max(Number(args.limit || 20), 1), 50);
  const items = [];

  function collectFrom(folder, label) {
    const files = folder.getFiles();
    while (files.hasNext() && items.length < limit) {
      const f = files.next();
      items.push({
        id: f.getId(),
        name: f.getName(),
        mimeType: f.getMimeType(),
        webViewLink: f.getUrl(),
        updatedAt: f.getLastUpdated().toISOString(),
        sizeBytes: f.getSize(),
        folderName: label
      });
    }
  }

  collectFrom(target.folder, target.path);
  if (!args.subfolder) {
    const subs = target.folder.getFolders();
    while (subs.hasNext() && items.length < limit) {
      const sf = subs.next();
      collectFrom(sf, target.path + '/' + sf.getName());
    }
  }

  items.sort(function (a, b) {
    return String(b.updatedAt || '').localeCompare(String(a.updatedAt || ''));
  });
  return { folderPath: target.path, files: items.slice(0, limit) };
}

function jsonOut(obj) {
  return ContentService
    .createTextOutput(JSON.stringify(obj))
    .setMimeType(ContentService.MimeType.JSON);
}
''';
}
