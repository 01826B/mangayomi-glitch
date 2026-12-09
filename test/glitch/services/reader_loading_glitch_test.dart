import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/glitch/services/http/image_client_glitch.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/src/rust/frb_generated.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test(
    'image connections are reused and network changes select a fresh client',
    () {
      final before = app.customDns;
      addTearDown(() => app.customDns = before);
      final first = imageHttpClientGlitch(showCloudFlareError: true);
      expect(imageHttpClientGlitch(showCloudFlareError: true), same(first));
      expect(
        imageHttpClientGlitch(showCloudFlareError: false),
        isNot(same(first)),
      );
      app.customDns = '127.0.0.2';
      expect(
        imageHttpClientGlitch(showCloudFlareError: true),
        isNot(same(first)),
      );
    },
  );

  test('native image requests reuse one TCP connection', () async {
    await RustLib.init();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final ports = <int>{};
    server.listen((request) async {
      ports.add(request.connectionInfo!.remotePort);
      request.response.add(List.filled(4096, 1));
      await request.response.close();
    });
    final uri = Uri.parse('http://127.0.0.1:${server.port}/page');
    final watch = Stopwatch()..start();
    for (var i = 0; i < 10; i++) {
      await MClient.init().get(uri);
    }
    final oldMillis = watch.elapsedMicroseconds / 1000;
    final oldConnections = ports.length;
    ports.clear();
    watch.reset();
    for (var i = 0; i < 10; i++) {
      await imageHttpClientGlitch(showCloudFlareError: true).get(uri);
    }
    expect(ports.length, 1);
    expect(oldConnections, 10);
    debugPrint(
      '10 image requests: $oldConnections -> ${ports.length} TCP connections, $oldMillis ms -> ${watch.elapsedMicroseconds / 1000} ms',
    );
  }, skip: !const bool.fromEnvironment('GLITCH_NATIVE_DOWNLOAD_TEST'));
}
