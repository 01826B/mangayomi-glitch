import 'serve_glitch.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/translate/assistant_admin_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';

void main() {
  test(
    'management authenticates and preserves secret omission or deletion',
    () async {
      final seen = <Map<String, dynamic>>[];
      final server = await serveGlitch((request) async {
        expect(request.uri.path, '/v1/admin/request');
        expect(request.headers.value('authorization'), 'Bearer server-token');
        seen.add(
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>,
        );
        request.response.write(jsonEncode({'status': 202, 'body': '{}'}));
        await request.response.close();
      });
      final config = RemoteUpscaleConfigGlitch(
        url: 'http://127.0.0.1:${server.port}',
        token: 'server-token',
      );
      await assistantAdminGlitch(config, '/api/settings', {
        'OpenaiModel': 'model',
      });
      await assistantAdminGlitch(config, '/api/settings', {'OpenaiApiKey': ''});
      expect((seen[0]['body'] as Map).containsKey('OpenaiApiKey'), false);
      expect(seen[1]['body']['OpenaiApiKey'], '');
    },
  );
  test('management reports server errors', () async {
    final server = await serveGlitch((request) async {
      await request.drain<void>();
      request.response.write(
        jsonEncode({
          'status': 400,
          'body': jsonEncode({'error': 'invalid settings limits'}),
        }),
      );
      await request.response.close();
    });
    await expectLater(
      assistantAdminGlitch(
        RemoteUpscaleConfigGlitch(url: 'http://127.0.0.1:${server.port}'),
        '/api/settings',
        {'Concurrency': 0},
      ),
      throwsA(isA<HttpException>()),
    );
  });
}
