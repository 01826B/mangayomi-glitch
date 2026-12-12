import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/more/settings/assistant_admin_screen_glitch.dart';
import 'package:mangayomi/glitch/services/translate/assistant_client_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

import 'assistant_fake_glitch.dart';

void main() {
  testWidgets('WireGuard settings save, validate and show status and peers', (
    tester,
  ) async {
    final fake = AssistantFakeGlitch();
    await fake.open(tester);
    Future<void> enter(String title, String value, {bool saved = true}) async {
      if (find.byType(TextField).evaluate().isEmpty) {
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
      }
      final before = fake.calls.length;
      await tester.enterText(find.byType(TextField), value);
      await tester.tap(find.text('Save'));
      if (saved) {
        await tester.pump();
        await fake.settle(tester);
        expect(find.byType(TextField), findsNothing);
      } else {
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget, reason: value);
        expect(fake.calls.length, before, reason: value);
      }
    }

    expect(find.text('WIREGUARD EXIT NODE'), findsOneWidget);
    expect(
      assistantSubtitleGlitch(tester, 'wireguard-status'),
      'Running · UDP 45820',
    );
    expect(assistantSubtitleGlitch(tester, 'wireguard-peers'), '1');
    expect(assistantSubtitleGlitch(tester, 'WireguardDns'), 'System resolver');
    expect(
      tester
          .widget<ShioriSettingRow>(
            find.widgetWithText(ShioriSettingRow, 'phone'),
          )
          .subtitle,
      '10.66.0.2 · abcdEFGH · Seen within 1 hour',
    );

    for (final bad in ['x', '0', '65536']) {
      await enter('UDP port', bad, saved: false);
    }
    await enter('UDP port', '51820');
    expect(fake.calls.last, [
      '/api/settings',
      {'WireguardPort': 51820},
    ]);
    expect(
      assistantSubtitleGlitch(tester, 'wireguard-status'),
      'Running · UDP 51820',
    );

    for (final bad in ['dns.example', '9.9.9.9:99999', '9.9.9']) {
      await enter('DNS server', bad, saved: false);
    }
    expect(find.text('Enter an IP address or IP:port.'), findsOneWidget);
    await enter('DNS server', '9.9.9.9:5353');
    expect(fake.calls.last, [
      '/api/settings',
      {'WireguardDns': '9.9.9.9:5353'},
    ]);
    await enter('DNS server', '');
    expect(fake.calls.last, [
      '/api/settings',
      {'WireguardDns': ''},
    ]);

    for (final bad in ['10.0.0.0/8', '10.66.0.0', '10.66.0.0/30', '::/64']) {
      await enter('Tunnel subnet', bad, saved: false);
    }
    expect(find.text('Enter a.b.c.d/16 to /29.'), findsOneWidget);
    await enter('Tunnel subnet', '10.9.0.0/24');
    expect(fake.calls.last, [
      '/api/settings',
      {'WireguardSubnet': '10.9.0.0/24'},
    ]);

    await tester.tap(
      find.widgetWithText(ShioriSwitchRow, 'Allow private destinations'),
    );
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'WireguardAllowPrivate': true},
    ]);

    await tester.tap(find.byTooltip('Remove peer'));
    await tester.pumpAndSettle();
    expect(find.text('phone is removed from the exit node.'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/wireguard/peer/delete',
      {'address': '10.66.0.2'},
    ]);
    expect(find.text('phone'), findsNothing);
    expect(assistantSubtitleGlitch(tester, 'wireguard-peers'), '0');

    fake.failNext = 'binding udp port 53: Address already in use';
    await enter('UDP port', '53');
    expect(fake.calls.last, [
      '/api/settings',
      {'WireguardPort': 53},
    ]);
    expect(
      find.text('binding udp port 53: Address already in use'),
      findsOneWidget,
    );
    expect(
      assistantSubtitleGlitch(tester, 'wireguard-status'),
      'Error · binding udp port 53: Address already in use',
    );

    await tester.tap(
      find.widgetWithText(ShioriSwitchRow, 'WireGuard exit node'),
    );
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'Wireguard': false},
    ]);
    expect(assistantSubtitleGlitch(tester, 'wireguard-status'), 'Off');
    await fake.close(tester);
  });

  testWidgets('a server without WireGuard settings shows no WireGuard group', (
    tester,
  ) async {
    final fake = AssistantFakeGlitch();
    fake.settings.removeWhere((key, _) => key.startsWith('Wireguard'));
    fake.settings.removeWhere(
      (key, _) =>
          key.startsWith('Cast') ||
          key == 'DownloadMaxBytes' ||
          key.startsWith('Sni') ||
          key.startsWith('Doh') ||
          key.endsWith('Instructions'),
    );
    await fake.open(tester);
    expect(find.text('WIREGUARD EXIT NODE'), findsNothing);
    expect(find.text('WireGuard exit node'), findsNothing);
    expect(find.text('CAST RELAY'), findsNothing);
    expect(find.text('DELEGATED DOWNLOADS'), findsNothing);
    expect(find.text('NETWORK'), findsNothing);
    expect(find.text('SNI fragmentation'), findsNothing);
    expect(find.text('TRANSLATION INSTRUCTIONS'), findsNothing);
    expect(find.text('FEATURE SETTINGS'), findsNothing);
    await fake.close(tester);
  });

  testWidgets('cast relay and download limit save', (tester) async {
    final fake = AssistantFakeGlitch();
    await fake.open(tester);
    expect(assistantSubtitleGlitch(tester, 'CastListen'), ':8788');
    expect(
      assistantSubtitleGlitch(tester, 'CastPublicUrl'),
      'http://100.1.2.3:8788',
    );
    expect(
      assistantSubtitleGlitch(tester, 'cast-status'),
      'Running · :8788 · no address the TV reaches',
    );
    expect(assistantSubtitleGlitch(tester, 'DownloadMaxBytes'), '16');

    await tester.tap(find.text('Address the TV reaches'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'http://tv.example:8788');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'CastPublicUrl': 'http://tv.example:8788'},
    ]);
    expect(
      assistantSubtitleGlitch(tester, 'cast-status'),
      'Running · :8788 · http://tv.example:8788',
    );

    await tester.tap(find.text('Result storage limit (GiB)'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '16',
    );
    await tester.enterText(find.byType(TextField), '0');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '20');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'DownloadMaxBytes': 20 << 30},
    ]);
    expect(assistantSubtitleGlitch(tester, 'DownloadMaxBytes'), '20');

    await tester.tap(find.widgetWithText(ShioriSwitchRow, 'Cast relay'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'Cast': false},
    ]);
    expect(assistantSubtitleGlitch(tester, 'cast-status'), 'Off');
    await fake.close(tester);
  });

  testWidgets('network settings save and validate', (tester) async {
    final fake = AssistantFakeGlitch();
    await fake.open(tester);
    expect(assistantSubtitleGlitch(tester, 'SniFragments'), '3');
    expect(assistantSubtitleGlitch(tester, 'SniDelayMs'), '2');
    expect(
      assistantSubtitleGlitch(tester, 'DohUrl'),
      'https://cloudflare-dns.com/dns-query',
    );

    await tester.tap(find.widgetWithText(ShioriSwitchRow, 'SNI fragmentation'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'SniFragment': true},
    ]);

    await tester.tap(find.text('Fragments'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '9');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '5');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'SniFragments': 5},
    ]);
    expect(assistantSubtitleGlitch(tester, 'SniFragments'), '5');

    await tester.tap(find.widgetWithText(ShioriSwitchRow, 'DNS over HTTPS'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'Doh': true},
    ]);

    await tester.tap(find.text('DoH address'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'cloudflare');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      'https://dns.google/dns-query',
    );
    await tester.tap(find.text('Save'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'DohUrl': 'https://dns.google/dns-query'},
    ]);
    expect(
      assistantSubtitleGlitch(tester, 'DohUrl'),
      'https://dns.google/dns-query',
    );
    await fake.close(tester);
  });

  testWidgets('WireGuard settings without a peer list show status only', (
    tester,
  ) async {
    final fake = AssistantFakeGlitch();
    fake.settings['Wireguard'] = false;
    await fake.open(tester);
    expect(assistantSubtitleGlitch(tester, 'wireguard-status'), 'Off');
    expect(assistantSubtitleGlitch(tester, 'wireguard-peers'), '0');
    expect(find.byTooltip('Remove peer'), findsNothing);
    await fake.close(tester);
  });

  testWidgets('server management keeps the server rows without feature links', (
    tester,
  ) async {
    final fake = AssistantFakeGlitch();
    fake.state['tools'] = [
      {'name': 'janai', 'installed': true},
    ];
    fake.state['update'] = {'latest': '0.9.45', 'newer': true};
    await fake.open(tester);
    for (final key in [
      'Listen',
      'Token',
      'Log',
      'Trace',
      'TrayMode',
      'Cast',
      'CastListen',
      'CastPublicUrl',
      'cast-status',
      'DownloadMaxBytes',
      'SniFragment',
      'SniFragments',
      'SniDelayMs',
      'Doh',
      'DohUrl',
      'tool-janai',
      'update-check',
      'update-install',
    ]) {
      expect(
        find.byKey(ValueKey('assistant-$key')),
        findsOneWidget,
        reason: key,
      );
    }
    expect(find.text('0.9.44'), findsOneWidget);
    expect(find.text('Server management'), findsOneWidget);
    for (final moved in ['Concurrency', 'OCRConcurrency', 'TranslateModel']) {
      expect(find.byKey(ValueKey('assistant-$moved')), findsNothing);
    }
    // Feature links live on the Glitch Assistant screen only.
    expect(find.text('Upscale'), findsNothing);
    expect(find.text('Translation'), findsNothing);
    expect(assistantGroupTitlesGlitch(tester), [
      'Server',
      'Delegated downloads',
      'Cast relay',
      'Network',
      'WireGuard exit node',
      'Logs',
      'Models',
    ]);

    await tester.tap(find.byKey(const ValueKey('assistant-tool-janai')));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/tools/install',
      {'name': 'janai'},
    ]);
    await fake.close(tester);
  });

  testWidgets(
    'closing server management still saves the rotated connection token',
    (tester) async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      tester.view.physicalSize = const Size(1200, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late HttpServer server;
      var token = 'old-token';
      final mutations = <Map<String, dynamic>>[];
      await tester.runAsync(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          expect(request.headers.value('authorization'), 'Bearer $token');
          final body = jsonDecode(
            await utf8.decoder.bind(request).join(),
          ) as Map<String, dynamic>;
          if (body['path'] == '/api/settings') {
            mutations.add(body['body'] as Map<String, dynamic>);
            token = body['body']['Token'] as String;
            request.response.write(jsonEncode({'status': 202, 'body': '{}'}));
          } else {
            request.response.write(
              jsonEncode({
                'status': 200,
                'body': jsonEncode({
                  'version': 'test',
                  'settings': {
                    'Listen': ':8787',
                    'Concurrency': 1,
                    'MaxPixels': 0,
                    'OCRConcurrency': 2,
                    'TranslateManga': 'openai',
                    'TranslateNovel': 'openai',
                    'OpenaiModel': 'model',
                    'ClaudeModel': '',
                  },
                  'TokenConfigured': true,
                  'OpenaiApiKeyConfigured': true,
                  'ClaudeApiKeyConfigured': false,
                  'tools': [],
                  'translateModels': [],
                  'install': {'busy': false},
                  'update': {},
                  'remote': {'busy': false, 'error': ''},
                }),
              }),
            );
          }
          await request.response.close();
        });
      });
      addTearDown(() => server.close(force: true));
      addTearDown(assistantClientResetGlitch);
      final config = AssistantConfigGlitch(
        RemoteUpscaleConfigGlitch(
          url: 'http://127.0.0.1:${server.port}',
          token: token,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          remoteUpscaleConfigProviderGlitch.overrideWith(() => config),
        ],
      );
      addTearDown(container.dispose);
      await tester.runAsync(() async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: AssistantAdminScreenGlitch()),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      for (
        var i = 0;
        i < 100 && find.text('Server token').evaluate().isEmpty;
        i++
      ) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      expect(find.text('Server token'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Server management'), findsOneWidget);
      expect(find.text('WIREGUARD EXIT NODE'), findsNothing);
      expect(find.text('old-token'), findsNothing);
      await tester.tap(find.text('Server token'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        true,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
      await tester.enterText(find.byType(TextField), 'new-token');
      await tester.tap(find.text('Save'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SizedBox(),
        ),
      );
      for (var i = 0; i < 60 && config.config.token != 'new-token'; i++) {
        await tester.pump(const Duration(milliseconds: 500));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
      }
      await tester.pumpAndSettle();
      expect(mutations, [
        {'Token': 'new-token'},
      ]);
      expect(config.config.token, 'new-token');
      expect(find.text('new-token'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
