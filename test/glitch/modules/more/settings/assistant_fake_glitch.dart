import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/more/settings/assistant_admin_screen_glitch.dart';
import 'package:mangayomi/glitch/services/translate/assistant_client_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

import '../../../services/translate/serve_glitch.dart';

class AssistantConfigGlitch extends RemoteUpscaleConfigNotifierGlitch {
  AssistantConfigGlitch(this.config);
  RemoteUpscaleConfigGlitch config;
  @override
  Future<RemoteUpscaleConfigGlitch> build() async => config;
  @override
  Future<void> set(RemoteUpscaleConfigGlitch value) async {
    config = value;
    state = AsyncData(value);
  }
}

/// A fake Glitch Assistant behind `serveGlitch`, with its settings and the
/// admin calls it received.
class AssistantFakeGlitch {
  final settings = <String, dynamic>{
    'Listen': ':8787',
    'Concurrency': 1,
    'MaxPixels': 0,
    'OCRConcurrency': 2,
    'TranslateModel': 'gemma4-e4b',
    'LocalApiModel': 'gemma4-e4b',
    'LlmContext': 4096,
    'Log': false,
    'Trace': false,
    'OCRWarm': false,
    'TranslateWarm': true,
    'LocalApi': false,
    'TrayMode': false,
    'OpenaiModel': '',
    'ClaudeModel': '',
    'Wireguard': true,
    'WireguardPort': 45820,
    'WireguardDns': '',
    'WireguardAllowPrivate': false,
    'WireguardSubnet': '10.66.0.0/24',
    'Cast': true,
    'CastListen': '',
    'CastPublicUrl': '',
    'DownloadMaxBytes': 16 << 30,
    'SniFragment': false,
    'SniFragments': 3,
    'SniDelayMs': 2,
    'Doh': false,
    'DohUrl': 'https://cloudflare-dns.com/dns-query',
    'TranslateMangaInstructions': 'manga rule',
    'TranslateNovelInstructions': '',
  };
  final peers = <Map<String, dynamic>>[
    {
      'label': 'phone',
      'address': '10.66.0.2',
      'fingerprint': 'abcdEFGH',
      'created': 1,
      'last_seen': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    },
  ];
  final calls = <List<Object>>[];
  final state = <String, dynamic>{
    'version': '0.9.44',
    'tools': [],
    'install': {'busy': false},
    'update': {},
    'translateModels': [],
    'castDefaultPublicUrl': 'http://100.1.2.3:8788',
    'translationInstructionDefaults': {
      'TranslateMangaInstructions': 'default manga',
      'TranslateNovelInstructions': 'default novel',
    },
  };
  String remoteError = '';
  String? failNext;

  /// When set, `/api/state` fails with this error code.
  String? stateError;
  late HttpServer server;

  Map<String, dynamic> get wireguard => failNext == null && remoteError.isEmpty
      ? settings['Wireguard'] == true
            ? {
                'enabled': true,
                'port': settings['WireguardPort'],
                'peers': peers.length,
                'peer_list': peers,
              }
            : {'enabled': false, 'port': settings['WireguardPort']}
      : {
          'enabled': false,
          'port': settings['WireguardPort'],
          'error': remoteError,
        };

  Future<void> start(WidgetTester tester) => tester.runAsync(() async {
    server = await serveGlitch((request) async {
      expect(request.headers.value('authorization'), 'Bearer test');
      final message =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final path = message['path'] as String;
      var status = 200;
      Map<String, dynamic> reply = {};
      if (path == '/api/state' && stateError != null) {
        status = 401;
        reply = {'error': stateError};
      } else if (path == '/api/state') {
        reply = {
          ...state,
          'settings': settings,
          'remote': {'busy': false, 'error': remoteError},
          if (settings.containsKey('Wireguard')) 'wireguard': wireguard,
          if (settings['Cast'] == true)
            'cast': {
              'listen': ':8788',
              'public_url': settings['CastPublicUrl'],
            },
        };
      } else if (path == '/api/translation/cache') {
        reply = {'series': state['cache'] ?? []};
      } else {
        status = 202;
        final body = Map<String, dynamic>.from(message['body'] as Map);
        calls.add([path, body]);
        remoteError = failNext ?? '';
        failNext = null;
        if (path == '/api/settings') settings.addAll(body);
        if (path == '/api/wireguard/peer/delete') {
          peers.removeWhere((peer) => peer['address'] == body['address']);
        }
      }
      request.response.write(
        jsonEncode({'status': status, 'body': jsonEncode(reply)}),
      );
      await request.response.close();
    });
  });

  Future<void> open(
    WidgetTester tester, {
    Widget home = const AssistantAdminScreenGlitch(),
    String ready = 'Server token',
  }) async {
    this.ready = ready;
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
    addTearDown(assistantClientResetGlitch);
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await start(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          remoteUpscaleConfigProviderGlitch.overrideWith(
            () => AssistantConfigGlitch(
              RemoteUpscaleConfigGlitch(
                url: 'http://127.0.0.1:${server.port}',
                token: 'test',
              ),
            ),
          ),
        ],
        child: MaterialApp(home: home),
      ),
    );
    await settle(tester);
  }

  String ready = 'Server token';

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 80; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (find.text(ready).evaluate().isNotEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty) {
        return;
      }
    }
    fail('assistant settings did not settle');
  }

  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }
}

String? assistantSubtitleGlitch(WidgetTester tester, String key) => tester
    .widget<ShioriSettingRow>(find.byKey(ValueKey('assistant-$key')))
    .subtitle;

List<String?> assistantGroupTitlesGlitch(WidgetTester tester) => [
  for (final group in tester.widgetList<ShioriSettingsGroup>(
    find.byType(ShioriSettingsGroup),
  ))
    group.title,
];
