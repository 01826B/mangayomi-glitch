import 'dart:async';
import 'dart:io';

class LoopbackServerGlitch {
  LoopbackServerGlitch(this.handle, {this.bind = HttpServer.bind});
  final void Function(HttpRequest) handle;
  final Future<HttpServer> Function(dynamic, int) bind;
  HttpServer? _server;
  Future<int>? _starting;
  int port = 0;
  final _token = DateTime.now().microsecondsSinceEpoch.toString();

  Future<int> ensure() =>
      _starting ??= _ensure().whenComplete(() => _starting = null);

  Future<bool> _alive() async {
    if (_server == null) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 1);
    client.findProxy = (_) => 'DIRECT';
    try {
      final request = await client.getUrl(
        Uri.http('127.0.0.1:$port', '/glitch_health'),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 1),
      );
      final valid =
          response.statusCode == 204 &&
          response.headers.value('x-glitch-bridge') == _token;
      await response.drain<void>().timeout(const Duration(seconds: 1));
      return valid;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<int> _ensure() async {
    if (await _alive()) return port;
    final previous = _server;
    _server = null;
    await previous?.close(force: true);
    HttpServer server;
    try {
      server = await bind(InternetAddress.loopbackIPv4, port);
    } on SocketException {
      if (port == 0) rethrow;
      server = await bind(InternetAddress.loopbackIPv4, 0);
    }
    _server = server;
    port = server.port;
    server.listen(
      (request) {
        if (request.method == 'GET' && request.uri.path == '/glitch_health') {
          request.response.statusCode = HttpStatus.noContent;
          request.response.headers.set('x-glitch-bridge', _token);
          unawaited(request.response.close());
        } else {
          handle(request);
        }
      },
      onDone: () {
        if (identical(_server, server)) _server = null;
      },
      onError: (Object error) {
        if (identical(_server, server)) _server = null;
        unawaited(server.close(force: true));
      },
      cancelOnError: true,
    );
    return port;
  }

  Future<void> close() async {
    try {
      await _starting;
    } catch (_) {}
    final server = _server;
    _server = null;
    await server?.close(force: true);
    port = 0;
  }
}
