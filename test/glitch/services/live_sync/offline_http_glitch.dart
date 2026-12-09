import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

class _OfflineClientGlitch implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      Future.error(const SocketException('offline'));
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _OfflineOverridesGlitch extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _OfflineClientGlitch();
}

void useOfflineHttpGlitch() {
  final overrides = HttpOverrides.current;
  HttpOverrides.global = _OfflineOverridesGlitch();
  addTearDown(() => HttpOverrides.global = overrides);
}
