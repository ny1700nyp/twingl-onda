import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native bridge for on-device AI stacks (Android / iOS).
///
/// The Kotlin / Swift side returns a JSON string describing what is linked or
/// installed on the device (TensorFlow Lite runtime, AICore presence, Core ML,
/// etc.). This is **diagnostics + integration points**, not a full hosted LLM.
class OnDeviceAiChannel {
  OnDeviceAiChannel._();

  static const MethodChannel _channel = MethodChannel('com.twingl.onda/on_device_ai');

  /// JSON describing local ML capabilities and integration hints.
  static Future<String> getEnvironmentReport() async {
    if (kIsWeb) {
      return '{"platform":"web","note":"On-device native stacks are not available on web."}';
    }
    if (!(Platform.isAndroid || Platform.isIOS)) {
      return '{"platform":"${Platform.operatingSystem}","note":"Only Android and iOS native bridges are implemented."}';
    }
    try {
      final value = await _channel.invokeMethod<String>('getEnvironmentReport');
      return value ?? '{}';
    } on MissingPluginException {
      return '{"error":"MissingPluginException","note":"Native MethodChannel handler not registered (tests/desktop or engine not ready)."}';
    } catch (e, st) {
      return '{"error":"${e.runtimeType}","message":"${e.toString().replaceAll('"', "'")}","stack":"${st.toString().replaceAll('"', "'")}"}';
    }
  }

  /// On-device generation: **Android** (Gemini Nano via ML Kit Prompt API + AICore) or
  /// **iOS** (Foundation Models / Apple Intelligence). Returns plain text or a line
  /// starting with `[[nano_error]]` / `[[apple_error]]` when the stack declines.
  static Future<String> generateOnDevice({required String prompt}) async {
    if (kIsWeb) {
      return '[[nano_error]] On-device generation is not available on web.';
    }
    if (!(Platform.isAndroid || Platform.isIOS)) {
      return '[[nano_error]] Unsupported platform: ${Platform.operatingSystem}';
    }
    try {
      final value = await _channel.invokeMethod<String>('nanoGenerateContent', <String, dynamic>{
        'prompt': prompt,
      });
      return value ?? '';
    } on MissingPluginException {
      return '[[nano_error]] MissingPluginException';
    } catch (e) {
      return '[[nano_error]] ${e.runtimeType}: $e';
    }
  }
}
