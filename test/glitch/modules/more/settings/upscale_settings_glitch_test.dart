import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/manga/reader/remote_upscale_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/assistant_server_settings_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/upscale_settings_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/model_store_glitch.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:shiori/shiori.dart';

import 'assistant_fake_glitch.dart';

class _Global extends MangaUpscaleSettingGlitch {
  _Global(this.mode);
  final MangaUpscaleModeGlitch mode;
  @override
  Future<MangaUpscaleModeGlitch> build() async => mode;
}

Widget _page(
  String language,
  MangaUpscaleModeGlitch mode,
  RemoteUpscaleConfigGlitch remote, {
  List<MangaUpscaleModeGlitch>? available,
}) => ProviderScope(
  overrides: [
    installedUpscaleModelsProviderGlitch.overrideWith((ref) async => {1}),
    if (available != null)
      availableMangaUpscaleModesProviderGlitch.overrideWith((ref) => available),
    mangaUpscaleProviderGlitch.overrideWith(() => _Global(mode)),
    remoteUpscaleConfigProviderGlitch.overrideWith(
      () => AssistantConfigGlitch(remote),
    ),
  ],
  child: MaterialApp(
    locale: Locale(language),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: appLocalizationsDelegates,
    home: const Scaffold(
      body: SingleChildScrollView(child: UpscaleMangaSettingsGlitch()),
    ),
  ),
);

List<String?> _groups(WidgetTester tester) => tester
    .widgetList<ShioriSettingsGroup>(find.byType(ShioriSettingsGroup))
    .map((group) => group.title)
    .toList();

void main() {
  testWidgets('model choice rows explain each bundled model', (tester) async {
    const models = [
      MangaUpscaleModeGlitch.openComicFast,
      MangaUpscaleModeGlitch.artCnn,
      MangaUpscaleModeGlitch.fallinSoft,
    ];
    await tester.pumpWidget(
      _page(
        'en',
        MangaUpscaleModeGlitch.waifu2x,
        const RemoteUpscaleConfigGlitch(),
        available: [MangaUpscaleModeGlitch.waifu2x, ...models],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Model'));
    await tester.pumpAndSettle();

    for (final mode in models) {
      final choice = find.ancestor(
        of: find.text(mode.label(false)),
        matching: find.byType(ListTile),
      );
      final subtitle = tester.widget<ListTile>(choice).subtitle;
      expect(subtitle, isA<Text>());
      expect((subtitle as Text).data, isNotEmpty);
    }
  });

  for (final language in ['ko', 'en']) {
    final ko = language == 'ko';
    final common = ko
        ? ['모델 및 기록', '미리 처리', '표시', '저장공간']
        : ['Models and activity', 'Ahead of reading', 'Display', 'Storage'];

    testWidgets('this device shows only its own options in $language', (
      tester,
    ) async {
      await tester.pumpWidget(
        _page(
          language,
          MangaUpscaleModeGlitch.waifu2x,
          const RemoteUpscaleConfigGlitch(url: 'http://s'),
        ),
      );
      await tester.pumpAndSettle();
      expect(_groups(tester), [null, ko ? '이 기기' : 'This device', ...common]);
      for (final row
          in ko
              ? ['처리 장치', '모델', '업스케일 최대 픽셀', '업스케일 모델 관리', '모델 로그']
              : [
                  'Run on',
                  'Model',
                  'Upscale pixel limit',
                  'Manage upscale models',
                  'Model log',
                ]) {
        expect(find.text(row), findsOneWidget, reason: row);
      }
      expect(find.byType(RemoteUpscaleOptionTilesGlitch), findsNothing);
      expect(find.byType(AssistantServerSettingsLinkGlitch), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'the Glitch Assistant shows only its own options in $language',
      (tester) async {
        await tester.pumpWidget(
          _page(
            language,
            MangaUpscaleModeGlitch.realcugan,
            const RemoteUpscaleConfigGlitch(enabled: true, url: 'http://s'),
          ),
        );
        await tester.pumpAndSettle();
        expect(_groups(tester), [
          null,
          ko ? '글리치 어시스턴트' : 'Glitch Assistant',
          ...common,
        ]);
        for (final row
            in ko
                ? ['결과 형식', '이 기기의 동시 요청 수', '서버 설정']
                : [
                    'Result format',
                    'Concurrent requests from this device',
                    'Server settings',
                  ]) {
          expect(find.text(row), findsOneWidget, reason: row);
        }
        // One model picker only, and no device-only rows.
        expect(find.text(ko ? '업스케일 모델' : 'Upscale model'), findsNothing);
        expect(find.text(ko ? '리더 설정과 같음' : 'Same as reader'), findsNothing);
        expect(
          find.text(ko ? '업스케일 모델 관리' : 'Manage upscale models'),
          findsOneWidget,
        );
        expect(find.text(ko ? '모델 로그' : 'Model log'), findsOneWidget);
        expect(find.text('Real-CUGAN'), findsOneWidget);
        // Server values open on their own page.
        expect(find.byType(AssistantServerSettingsGlitch), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('off hides the model and both processors\' options', (
    tester,
  ) async {
    await tester.pumpWidget(
      _page(
        'en',
        MangaUpscaleModeGlitch.off,
        const RemoteUpscaleConfigGlitch(enabled: true, url: 'http://s'),
      ),
    );
    await tester.pumpAndSettle();
    expect(_groups(tester), [
      null,
      'Models and activity',
      'Ahead of reading',
      'Display',
      'Storage',
    ]);
    expect(find.text('Model'), findsNothing);
    expect(find.text('Upscale pixel limit'), findsNothing);
  });

  testWidgets(
    'off keeps model management available for a series that upscales',
    (tester) async {
      await tester.pumpWidget(
        _page(
          'en',
          MangaUpscaleModeGlitch.off,
          const RemoteUpscaleConfigGlitch(url: 'http://s'),
        ),
      );
      await tester.pumpAndSettle();
      expect(_groups(tester), [
        null,
        'This device',
        'Models and activity',
        'Ahead of reading',
        'Display',
        'Storage',
      ]);
      expect(find.text('Model'), findsNothing);
      expect(find.text('Manage upscale models'), findsOneWidget);
    },
  );

  testWidgets('the Glitch Assistant without a server links to its connection', (
    tester,
  ) async {
    await tester.pumpWidget(
      _page(
        'en',
        MangaUpscaleModeGlitch.mangajanai,
        const RemoteUpscaleConfigGlitch(enabled: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Connect Glitch Assistant'), findsOneWidget);
    expect(_groups(tester), [
      null,
      'Models and activity',
      'Ahead of reading',
      'Display',
      'Storage',
    ]);
    expect(find.text('JaNai'), findsOneWidget);
  });
}
