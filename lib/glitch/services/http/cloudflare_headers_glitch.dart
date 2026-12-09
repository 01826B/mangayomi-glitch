import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart';

bool applyStoredRequestHeadersGlitch(
  BaseRequest request, {
  required Map<String, String> cookieHeaders,
  required String? userAgent,
}) {
  final stored = cookiePairsGlitch(cookieHeaders[HttpHeaders.cookieHeader]);
  if (stored.isEmpty) return false;
  final merged = {
    ...stored,
    ...cookiePairsGlitch(request.headers[HttpHeaders.cookieHeader]),
  };
  final clearance = stored['cf_clearance'];
  final normalized = userAgentGlitch(userAgent);
  if (clearance != null) merged['cf_clearance'] = clearance;
  if (normalized.isNotEmpty &&
      (clearance != null ||
          request.headers[HttpHeaders.userAgentHeader] == null)) {
    request.headers[HttpHeaders.userAgentHeader] = normalized;
  }
  request.headers[HttpHeaders.cookieHeader] = merged.entries
      .map((entry) => '${entry.key}=${entry.value}')
      .join('; ');
  return true;
}

String userAgentGlitch(String? userAgent) {
  final value = (userAgent ?? '').trim();
  if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is String) return decoded.trim();
    } catch (_) {}
  }
  return value;
}

Map<String, String> cookiePairsGlitch(String? header) {
  final pairs = <String, String>{};
  for (final part in (header ?? '').split(';')) {
    final index = part.indexOf('=');
    if (index <= 0) continue;
    final key = part.substring(0, index).trim();
    if (key.isNotEmpty) pairs[key] = part.substring(index + 1).trim();
  }
  return pairs;
}
