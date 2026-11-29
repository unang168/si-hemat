import 'package:flutter/services.dart';

/// Native Android bridge (`id.sihemat/keep_awake`) that combines:
/// 1. `WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON` so the display never dims/sleeps
///    while AI statement/receipt OCR is running.
/// 2. `ImportKeepAliveService` (`dataSync` Foreground Service + partial `WakeLock`) so
///    even if the user manually turns off the screen, Android keeps CPU & network alive
///    until OCR completes.
class KeepAwakeService {
  const KeepAwakeService._();

  static const MethodChannel _channel = MethodChannel('id.sihemat/keep_awake');

  static Future<void> start({
    String title = 'Si-Hemat sedang memproses AI',
    String text = 'Proses tetap berjalan walau layar dimatikan...',
    bool keepScreenOn = true,
    bool useForegroundService = true,
  }) async {
    try {
      await _channel.invokeMethod<void>('start', {
        'title': title,
        'text': text,
        'keepScreenOn': keepScreenOn,
        'useForegroundService': useForegroundService,
      });
    } catch (_) {
      // Safe no-op on unit/widget tests or unsupported platforms.
    }
  }

  static Future<void> update({
    String? title,
    required String text,
  }) async {
    try {
      await _channel.invokeMethod<void>('update', {
        'title': ?title,
        'text': text,
      });
    } catch (_) {
      // Safe no-op on unit/widget tests or unsupported platforms.
    }
  }

  static Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {
      // Safe no-op on unit/widget tests or unsupported platforms.
    }
  }
}
