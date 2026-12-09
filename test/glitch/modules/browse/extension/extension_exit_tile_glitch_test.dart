import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/modules/browse/extension/extension_exit_tile_glitch.dart';
import 'package:mangayomi/glitch/modules/browse/extension/extension_reading_tile_glitch.dart';
import 'package:mangayomi/glitch/services/extension_reading_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';

import '../../../services/upscale/fake_assistant_token_glitch.dart';

import 'package:mangayomi/glitch/services/wireguard/exit_store_glitch.dart';
import 'package:mangayomi/glitch/services/wireguard/exit_tunnels_glitch.dart';
import 'package:mangayomi/glitch/services/wireguard/wireguard_tunnel_glitch.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  fakeAssistantTokenGlitch();
  late Directory directory;
  late ProviderContainer container;

  Future<void> prepare(
    WidgetTester tester, {
    String assistant = '',
    List<Map<String, String>> nodes = const [],
    Map<String, String> choices = const {},
  }) async {
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('glitch-exit-tile-');
      final remote = File('${directory.path}/remote.json');
      await remote.writeAsString('{"url":"$assistant"}');
      RemoteUpscaleConfigStoreGlitch.fileProvider = () async => remote;
      RemoteUpscaleConfigStoreGlitch.reset();
      await RemoteUpscaleConfigStoreGlitch.read();
      final nodeFile = File('${directory.path}/nodes.json');
      final choiceFile = File('${directory.path}/choices.json');
      await nodeFile.writeAsString(
        '[${nodes.map((node) => '{"id":"${node['id']}","name":"${node['name']}"}').join(',')}]',
      );
      await choiceFile.writeAsString(
        '{${choices.entries.map((entry) => '"${entry.key}":"${entry.value}"').join(',')}}',
      );
      exitNodesFileGlitch.file = () async => nodeFile;
      sourceExitFileGlitch.file = () async => choiceFile;
      await exitNodesFileGlitch.reload();
      await sourceExitFileGlitch.reload();
    });
    ExitTunnelsGlitch.instance = ExitTunnelsGlitch(
      tunnels: WireguardTunnelsGlitch(
        startNative: (_) async => (handle: 1, port: 6001),
        stopNative: (_) => true,
        statusNative: (_) => null,
      ),
      setRoute: (_, _) {},
      stamp: (_) => '',
    );
    container = ProviderContainer(
      overrides: [
        extensionReadingGlitchProvider.overrideWith(
          () => ExtensionReadingNotifierGlitch(
            ExtensionReadingStoreGlitch(() async => directory),
          ),
        ),
      ],
    );
    addTearDown(() {
      container.dispose();
      directory.deleteSync(recursive: true);
    });
  }

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    String locale = 'en',
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale(locale),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!(container.read(sourceExitGlitchProvider).hasValue &&
        container.read(exitNodesGlitchProvider).hasValue &&
        container.read(remoteUpscaleConfigProviderGlitch).hasValue)) {
      expect(DateTime.now().isBefore(deadline), isTrue, reason: 'timed out');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> pick(
    WidgetTester tester,
    String value,
    bool Function() done,
  ) async {
    final row = tester.widget<ShioriValueRow<String>>(
      find.byType(ShioriValueRow<String>),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    await tester.runAsync(() async {
      row.onChanged!(value);
      while (!done()) {
        expect(DateTime.now().isBefore(deadline), isTrue, reason: 'timed out');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
  }

  ShioriValueRow<String> row(WidgetTester tester) =>
      tester.widget(find.byType(ShioriValueRow<String>));

  testWidgets('row is hidden for a source that cannot use an exit', (
    tester,
  ) async {
    await prepare(tester);
    await show(
      tester,
      ExtensionReadingTileGlitch(
        source: Source(id: 42)
          ..itemType = ItemType.novel
          ..sourceCodeLanguage = SourceCodeLanguage.mihon,
      ),
    );
    expect(find.byType(ShioriValueRow<String>), findsNothing);
    expect(find.byType(Divider), findsNothing);
  });

  for (final type in ItemType.values) {
    testWidgets('row is offered for a ${type.name} source', (tester) async {
      await prepare(tester);
      await show(
        tester,
        ExtensionReadingTileGlitch(source: Source(id: 42)..itemType = type),
      );
      expect(find.text('Exit node'), findsOneWidget);
      expect(find.text('None'), findsOneWidget);
      expect(
        find.text('Extension default reading mode'),
        type == ItemType.manga ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('options list none, the assistant and each node', (tester) async {
    await prepare(
      tester,
      assistant: 'http://assistant.lan:8787',
      nodes: [
        {'id': 'a', 'name': 'home'},
        {'id': 'b', 'name': '도쿄'},
      ],
      choices: {'42': 'node:gone'},
    );
    await show(tester, const ExtensionExitTileGlitch(sourceId: 42));
    expect(
      [for (final option in row(tester).options) option.label],
      ['None', 'Glitch Assistant', 'home', '도쿄', 'gone (not on this device)'],
    );
    expect(find.text('gone (not on this device)'), findsOneWidget);
    await show(
      tester,
      const ExtensionExitTileGlitch(sourceId: 42),
      locale: 'ko',
    );
    expect(find.text('출구 노드'), findsOneWidget);
    expect(find.text('gone (이 기기에 없음)'), findsOneWidget);
    expect(row(tester).options.first.label, '없음');
  });

  testWidgets('assistant is listed only when its address is set', (
    tester,
  ) async {
    await prepare(tester, choices: {'42': 'assistant'});
    await show(tester, const ExtensionExitTileGlitch(sourceId: 42));
    expect(
      [for (final option in row(tester).options) option.label],
      ['None', 'Glitch Assistant (not on this device)'],
    );
  });

  testWidgets('selection persists and the assistant is checked first', (
    tester,
  ) async {
    await prepare(
      tester,
      assistant: 'http://assistant.lan:8787',
      nodes: [
        {'id': 'a', 'name': 'home'},
      ],
    );
    var offered = false;
    var asked = 0;
    await show(
      tester,
      ExtensionExitTileGlitch(
        sourceId: 42,
        assistantOffered: () async {
          asked++;
          return offered;
        },
      ),
    );
    await pick(tester, 'node:home', () => SourceExitGlitch.current[42] != null);
    expect(SourceExitGlitch.current, {42: 'node:home'});
    expect(find.text('home'), findsOneWidget);

    await pick(tester, 'assistant', () => asked == 1);
    expect(SourceExitGlitch.current, {42: 'node:home'});
    expect(
      find.text('Glitch Assistant does not offer an exit.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));

    offered = true;
    await pick(
      tester,
      'assistant',
      () => SourceExitGlitch.current[42] == 'assistant',
    );
    expect(find.text('Glitch Assistant'), findsOneWidget);
    await pick(tester, '', () => SourceExitGlitch.current.isEmpty);
    expect(
      await tester.runAsync(
        () => File('${directory.path}/choices.json').readAsString(),
      ),
      '{}',
    );
  });
}
