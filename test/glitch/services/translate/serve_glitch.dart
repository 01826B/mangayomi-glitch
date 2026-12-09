import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Future<HttpServer> serveAiApiGlitch(
  Future<void> Function(HttpRequest request) handler,
) => serveGlitch((request) async {
  if (request.method == 'GET' && request.uri.path.endsWith('/capabilities')) {
    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  } else {
    await handler(request);
  }
});

Future<HttpServer> serveGlitch(
  Future<void> Function(HttpRequest request) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen(handler);
  return server;
}
