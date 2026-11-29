import 'package:flutter/services.dart';

enum VoiceInputStatus {
  idle,
  listening,
  processing,
}

/// Reusable Android Speech-to-Text controller (`id-ID` Bahasa Indonesia) over
/// native `SpeechRecognizer` (with automatic `RecognizerIntent` fallback).
class VoiceInputController {
  VoiceInputController({
    MethodChannel? channel,
    this.onPartialResult,
    this.onFinalResult,
    this.onStatusChanged,
    this.onError,
    this.onSoundLevel,
  }) : _channel = channel ?? const MethodChannel('id.sihemat/voice_input') {
    _channel.setMethodCallHandler(_handleNativeCallback);
  }

  final MethodChannel _channel;
  final void Function(String text)? onPartialResult;
  final void Function(String text)? onFinalResult;
  final void Function(VoiceInputStatus status)? onStatusChanged;
  final void Function(String message)? onError;
  final void Function(double rmsDb)? onSoundLevel;

  VoiceInputStatus _status = VoiceInputStatus.idle;
  VoiceInputStatus get status => _status;
  bool get isListening => _status == VoiceInputStatus.listening;
  bool get isActive => _status != VoiceInputStatus.idle;

  /// Merges [spokenText] cleanly onto any existing [prefixText] the user had
  /// already typed before pressing the microphone button.
  static String mergeTranscript(String prefixText, String spokenText) {
    final prefix = prefixText.trimRight();
    final spoken = spokenText.trim();
    if (spoken.isEmpty) return prefix;
    if (prefix.isEmpty) return spoken;
    return '$prefix $spoken';
  }

  Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Starts Indonesian speech recognition. Returns `'inline'` or `'dialog'` on success,
  /// or `null` when unavailable/denied (after reporting via [onError]).
  Future<String?> startListening({String locale = 'id-ID'}) async {
    try {
      _setStatus(VoiceInputStatus.listening);
      final mode = await _channel.invokeMethod<String>(
        'startListening',
        {'locale': locale},
      );
      return mode ?? 'inline';
    } on PlatformException catch (e) {
      _setStatus(VoiceInputStatus.idle);
      onError?.call(
        e.message ?? 'Gagal memulai input suara (${e.code}).',
      );
      return null;
    } on MissingPluginException {
      _setStatus(VoiceInputStatus.idle);
      onError?.call('Input suara hanya didukung di perangkat Android.');
      return null;
    } catch (e) {
      _setStatus(VoiceInputStatus.idle);
      onError?.call('Gagal memulai input suara: $e');
      return null;
    }
  }

  Future<void> stopListening() async {
    try {
      await _channel.invokeMethod<void>('stopListening');
    } catch (_) {
      _setStatus(VoiceInputStatus.idle);
    }
  }

  Future<void> cancelListening() async {
    try {
      await _channel.invokeMethod<void>('cancelListening');
    } catch (_) {}
    _setStatus(VoiceInputStatus.idle);
  }

  Future<dynamic> _handleNativeCallback(MethodCall call) async {
    switch (call.method) {
      case 'onState':
        final raw = call.arguments?.toString() ?? 'idle';
        if (raw == 'listening') {
          _setStatus(VoiceInputStatus.listening);
        } else if (raw == 'processing') {
          _setStatus(VoiceInputStatus.processing);
        } else {
          _setStatus(VoiceInputStatus.idle);
        }
      case 'onPartial':
        final text = call.arguments?.toString() ?? '';
        if (text.isNotEmpty) onPartialResult?.call(text);
      case 'onResult':
        final text = call.arguments?.toString() ?? '';
        _setStatus(VoiceInputStatus.idle);
        if (text.isNotEmpty) onFinalResult?.call(text);
      case 'onRms':
        final rms = (call.arguments as num?)?.toDouble() ?? 0.0;
        onSoundLevel?.call(rms);
      case 'onError':
        _setStatus(VoiceInputStatus.idle);
        if (call.arguments is Map) {
          final msg = (call.arguments as Map)['message']?.toString();
          if (msg != null && msg.isNotEmpty) onError?.call(msg);
        }
    }
  }

  void _setStatus(VoiceInputStatus next) {
    if (_status == next) return;
    _status = next;
    onStatusChanged?.call(next);
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
  }
}
