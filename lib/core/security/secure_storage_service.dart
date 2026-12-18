import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Abstraction over secure key-value storage for easy unit testing.
abstract class SecureKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureStorageKeys {
  static const String deviceId = 'sihemat_device_id';
  static const String familyId = 'sihemat_family_id';
  static const String memberId = 'sihemat_member_id';
  static const String familySecret = 'sihemat_family_secret';
  static const String geminiApiKey = 'sihemat_gemini_api_key';
  static const String geminiModel = 'sihemat_gemini_model';
  static const String aiProvider = 'sihemat_ai_provider';
  static const String nineRouterBaseUrl = 'sihemat_9router_base_url';
  static const String nineRouterApiKey = 'sihemat_9router_api_key';
  static const String nineRouterModel = 'sihemat_9router_model';
  static const String billNotificationsEnabled = 'sihemat_bill_notif_enabled';
  static const String billNotificationHour = 'sihemat_bill_notif_hour';
  static const String billNotificationMinute = 'sihemat_bill_notif_minute';
  static const String pinHash = 'sihemat_pin_hash';
  static const String appLockEnabled = 'sihemat_app_lock_enabled';
  static const String biometricEnabled = 'sihemat_biometric_enabled';
  static const String themeMode = 'sihemat_theme_mode';
  static const String autoLockSeconds = 'sihemat_auto_lock_seconds';
  static const String walletBankHints = 'sihemat_wallet_bank_hints';
  static const String driveBridgeMode = 'sihemat_drive_bridge_mode';
  static const String driveEndpointUrl = 'sihemat_drive_endpoint_url';
  static const String driveAuthToken = 'sihemat_drive_auth_token';
  static const String driveFolderName = 'sihemat_drive_folder_name';
  static const String driveFolderId = 'sihemat_drive_folder_id';
  static const String driveMcpUploadTool = 'sihemat_drive_mcp_upload_tool';
  static const String driveConvertExcelToSheets =
      'sihemat_drive_convert_sheets';
  static const String archiveRetentionDays = 'sihemat_archive_retention_days';
}

class FlutterSecureKeyStore implements SecureKeyStore {
  FlutterSecureKeyStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}
