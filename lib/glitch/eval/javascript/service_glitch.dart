part of '../../../eval/javascript/service.dart';

extension JavascriptServiceGlitch on JsExtensionService {
  String sourceBaseUrlGlitch() {
    final fallback = source.baseUrl ?? '';
    try {
      final value = _extensionCall<String>('baseUrl', fallback).trim();
      final uri = Uri.tryParse(value);
      if (uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty) {
        return value;
      }
    } catch (_) {}
    return fallback;
  }

  void resetBetweenCallsGlitch() {
    if (_isInitialized) _jsDomSelector.dispose();
  }
}
