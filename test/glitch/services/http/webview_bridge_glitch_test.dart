import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/services/remote_webview/remote_webview_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'bridge routes authenticated WebSockets and rotates the token on stop',
    () async {
      addTearDown(stopWebviewServerGlitch);
      await ensureWebviewServerGlitch();
      final token = webviewBridgeToken;
      expect(token, isNotEmpty);
      await ensureWebviewServerGlitch();
      expect(webviewBridgeToken, token);
      final url = 'ws://127.0.0.1:$cfPort${RemoteWebViewHost.path}';
      await expectLater(
        WebSocket.connect(url),
        throwsA(isA<WebSocketException>()),
      );
      final socket = await WebSocket.connect(
        url,
        headers: {RemoteWebViewHost.tokenHeader: token},
      );
      expect(
        await socket.first.timeout(const Duration(seconds: 5)),
        contains('hello'),
      );
      await socket.close();
      await stopWebviewServerGlitch();
      expect(webviewBridgeToken, isEmpty);
      expect(cfPort, 0);
      await ensureWebviewServerGlitch();
      expect(webviewBridgeToken, isNot(token));
    },
  );
}
