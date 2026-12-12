import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/more/settings/assistant_server_settings_glitch.dart';
import 'package:mangayomi/glitch/services/translate/assistant_client_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

import '../../../services/translate/serve_glitch.dart';
import 'assistant_fake_glitch.dart';

Widget _page(AssistantServerFeatureGlitch feature) => Scaffold(
  body: ListView(children: [AssistantServerSettingsGlitch(feature)]),
);

void main() {
  testWidgets('renders nothing while no Assistant address is set', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          remoteUpscaleConfigProviderGlitch.overrideWith(
            () => AssistantConfigGlitch(const RemoteUpscaleConfigGlitch()),
          ),
        ],
        child: MaterialApp(home: _page(AssistantServerFeatureGlitch.translate)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ShioriSettingsGroup), findsNothing);
    expect(find.byType(ShioriSettingRow), findsNothing);
  });

  testWidgets('upscale shows the two server rows and saves them', (
    tester,
  ) async {
    final fake = AssistantFakeGlitch();
    await fake.open(
      tester,
      home: _page(AssistantServerFeatureGlitch.upscale),
      ready: 'Server concurrency',
    );
    expect(assistantGroupTitlesGlitch(tester), ['Assistant server']);
    expect(assistantSubtitleGlitch(tester, 'Concurrency'), '1');
    expect(assistantSubtitleGlitch(tester, 'MaxPixels'), '0');
    expect(find.text('Server maximum pixels (0 = no limit)'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('assistant-OCRConcurrency')),
      findsNothing,
    );

    await tester.tap(find.text('Server concurrency'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '101');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '3');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'Concurrency': 3},
    ]);
    expect(assistantSubtitleGlitch(tester, 'Concurrency'), '3');
    await fake.close(tester);
  });

  testWidgets('translate shows its groups, instructions and stored list', (
    tester,
  ) async {
    final fake = AssistantFakeGlitch();
    fake.state['cache'] = [
      {'name': 'Series', 'chapters': 1, 'pages': 2, 'novels': 0, 'bytes': 10},
    ];
    await fake.open(
      tester,
      home: _page(AssistantServerFeatureGlitch.translate),
      ready: 'Server AI API',
    );
    expect(assistantGroupTitlesGlitch(tester), [
      'Assistant server',
      'Translation instructions',
      'Assistant stored translations',
    ]);
    // The server's own AI keys and its text recognition have their own
    // places, so nothing here looks like this device's AI API settings.
    for (final key in [
      'OpenaiApiKey',
      'OpenaiModel',
      'ClaudeApiKey',
      'ClaudeModel',
      'OCRConcurrency',
      'OCRWarm',
    ]) {
      expect(find.byKey(ValueKey('assistant-$key')), findsNothing, reason: key);
    }
    expect(find.text('Server AI API'), findsOneWidget);
    for (final key in [
      'TranslateModel',
      'LocalApiModel',
      'LlmContext',
      'TranslateWarm',
      'LocalApi',
      'TranslateMangaInstructions',
      'TranslateNovelInstructions',
      'cache-clear',
    ]) {
      expect(
        find.byKey(ValueKey('assistant-$key')),
        findsOneWidget,
        reason: key,
      );
    }
    for (final key in ['Concurrency', 'Listen', 'Token', 'Cast']) {
      expect(find.byKey(ValueKey('assistant-$key')), findsNothing, reason: key);
    }
    expect(
      assistantSubtitleGlitch(tester, 'TranslateMangaInstructions'),
      'manga rule',
    );
    expect(
      assistantSubtitleGlitch(tester, 'TranslateNovelInstructions'),
      'No extra instructions',
    );
    expect(find.text('Series'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('assistant-cache-clear'))).dy,
      greaterThan(tester.getTopLeft(find.text('Series')).dy),
    );

    await tester.tap(find.text('Novel instructions'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).maxLines, 8);
    await tester.tap(find.text('Reset to default'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/settings',
      {'TranslateNovelInstructions': 'default novel'},
    ]);
    expect(
      assistantSubtitleGlitch(tester, 'TranslateNovelInstructions'),
      'default novel',
    );

    await tester.tap(find.byKey(const ValueKey('assistant-cache-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pump();
    await fake.settle(tester);
    expect(fake.calls.last, [
      '/api/translation/cache/delete',
      {'all': true},
    ]);
    await fake.close(tester);
  });

  testWidgets('translate on an older Assistant shows per-kind models', (
    tester,
  ) async {
    final fake = AssistantFakeGlitch();
    fake.settings
      ..remove('TranslateModel')
      ..remove('LocalApiModel')
      ..remove('LlmContext')
      ..remove('LocalApi')
      ..remove('TranslateMangaInstructions')
      ..remove('TranslateNovelInstructions')
      ..['TranslateManga'] = 'gemma4-e4b'
      ..['TranslateNovel'] = 'gemma4-e4b';
    await fake.open(
      tester,
      home: _page(AssistantServerFeatureGlitch.translate),
      ready: 'Preload translation',
    );
    expect(find.text('Manga model'), findsOneWidget);
    expect(find.text('Novel model'), findsOneWidget);
    expect(find.text('Preload translation'), findsOneWidget);
    expect(find.text('Translation model (manga and novel)'), findsNothing);
    expect(find.text('Local model context (tokens)'), findsNothing);
    expect(assistantGroupTitlesGlitch(tester), [
      'Assistant server',
      'Assistant stored translations',
    ]);
    await fake.close(tester);
  });

  testWidgets('text recognition and the server AI API have their own groups', (
    tester,
  ) async {
    final fake = AssistantFakeGlitch();
    await fake.open(
      tester,
      home: _page(AssistantServerFeatureGlitch.recognition),
      ready: 'OCR concurrency',
    );
    expect(assistantGroupTitlesGlitch(tester), ['Assistant OCR']);
    for (final key in ['OCRConcurrency', 'OCRWarm']) {
      expect(
        find.byKey(ValueKey('assistant-$key')),
        findsOneWidget,
        reason: key,
      );
    }
    await fake.close(tester);

    final api = AssistantFakeGlitch();
    await api.open(
      tester,
      home: _page(AssistantServerFeatureGlitch.translateApi),
      ready: 'OpenAI API key',
    );
    expect(assistantGroupTitlesGlitch(tester), ['Server AI API']);
    for (final key in [
      'OpenaiApiKey',
      'OpenaiModel',
      'ClaudeApiKey',
      'ClaudeModel',
    ]) {
      expect(
        find.byKey(ValueKey('assistant-$key')),
        findsOneWidget,
        reason: key,
      );
    }
    expect(
      find.byKey(const ValueKey('assistant-TranslateModel')),
      findsNothing,
    );
    await api.close(tester);
  });

  testWidgets('an unreachable Assistant shows one row that retries', (
    tester,
  ) async {
    final fake = AssistantFakeGlitch()..stateError = 'unauthorized';
    await fake.open(
      tester,
      home: _page(AssistantServerFeatureGlitch.upscale),
      ready: 'Assistant server',
    );
    expect(find.byType(ShioriSettingRow), findsOneWidget);
    expect(assistantSubtitleGlitch(tester, 'retry'), 'Check the server token.');
    expect(find.text('Server concurrency'), findsNothing);

    fake.stateError = null;
    fake.ready = 'Server concurrency';
    await tester.tap(find.byKey(const ValueKey('assistant-retry')));
    await tester.pump();
    await fake.settle(tester);
    expect(find.byKey(const ValueKey('assistant-retry')), findsNothing);
    expect(assistantSubtitleGlitch(tester, 'Concurrency'), '1');
    await fake.close(tester);
  });

  testWidgets('translate: unified models save and the context is validated', (
    tester,
  ) async {
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
    addTearDown(assistantClientResetGlitch);
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = <String, dynamic>{
      'Listen': ':8787',
      'Concurrency': 1,
      'MaxPixels': 0,
      'OCRConcurrency': 2,
      'TranslateModel': 'gemma4-e4b',
      'TranslateManga': 'gemma4-e4b',
      'TranslateNovel': 'gemma4-e4b',
      'LlmContext': 4096,
      'LocalApiModel': 'gemma4-e4b',
      'LocalApi': false,
      'TranslateWarm': true,
      'TrayMode': false,
    };
    final mutations = <Map<String, dynamic>>[];
    late HttpServer server;
    await tester.runAsync(() async {
      server = await serveGlitch((request) async {
        final requestBody =
            jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final path = requestBody['path'];
        if (path == '/api/settings') {
          final patch = Map<String, dynamic>.from(requestBody['body'] as Map);
          mutations.add(patch);
          settings.addAll(patch);
        }
        request.response.write(
          jsonEncode({
            'status': path == '/api/settings' ? 202 : 200,
            'body': jsonEncode(
              path == '/api/state'
                  ? {
                      'version': '0.9.40',
                      'settings': settings,
                      'tools': [],
                      'install': {'busy': false},
                      'update': {},
                      'remote': {'busy': false},
                      'translateModels': [
                        {'name': 'gemma4-e4b', 'title': 'Gemma E4B'},
                        {'name': 'gemma4-12b', 'title': 'Gemma 12B'},
                        {
                          'name': 'openai',
                          'title': 'OpenAI API',
                          'cloud': true,
                        },
                        {
                          'name': 'claude',
                          'title': 'Claude API',
                          'cloud': true,
                        },
                      ],
                    }
                  : <String, dynamic>{},
            ),
          }),
        );
        await request.response.close();
      });
    });
    Future<void> finish() async {
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (find.text('Server AI API').evaluate().isNotEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty) {
          return;
        }
      }
      fail('assistant settings did not settle');
    }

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
        child: MaterialApp(home: _page(AssistantServerFeatureGlitch.translate)),
      ),
    );
    await finish();
    expect(find.text('Manga model'), findsNothing);
    expect(find.text('Novel model'), findsNothing);
    expect(find.text('Preload last used local model'), findsOneWidget);
    await tester.tap(find.text('Translation model (manga and novel)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI API'));
    await tester.pump();
    await finish();
    expect(mutations.last, {'TranslateModel': 'openai'});

    await tester.tap(find.text('Local API model'));
    await tester.pumpAndSettle();
    expect(find.text('OpenAI API'), findsNothing);
    expect(find.text('Claude API'), findsNothing);
    await tester.tap(find.text('Gemma 12B'));
    await tester.pump();
    await finish();
    expect(mutations.last, {'LocalApiModel': 'gemma4-12b'});

    await tester.tap(find.text('Local model context (tokens)'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '4096',
    );
    final before = mutations.length;
    for (final value in ['no', '1023', '262145']) {
      await tester.enterText(find.byType(TextField), value);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(mutations.length, before);
    }
    await tester.enterText(find.byType(TextField), '8192');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await finish();
    expect(mutations.last, {'LlmContext': 8192});
    for (final entry in [
      ('Local model OpenAI-compatible API', 'LocalApi', true),
      ('Preload last used local model', 'TranslateWarm', false),
    ]) {
      await tester.tap(find.widgetWithText(ShioriSwitchRow, entry.$1));
      await tester.pump();
      await finish();
      expect(mutations.last, {entry.$2: entry.$3});
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  });
}
