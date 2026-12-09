import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/l10n/generated/app_localizations_ko.dart';
import 'package:mangayomi/glitch/modules/more/settings/settings_index_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/settings_screen_glitch.dart';
import 'package:mangayomi/modules/more/settings/settings_search.dart';

void main() {
  test('enhancement search opens the moved Manga and Anime menus', () {
    for (final l10n in [AppLocalizationsKo(), AppLocalizationsEn()]) {
      final ko = l10n.localeName.startsWith('ko');
      for (final query in [
        ko ? '프레임 보간' : 'Frame interpolation',
        ko ? '기본 업스케일' : 'Default upscale',
      ]) {
        final hit = searchSettings(query, l10n).single;
        expect(hit.extra, 'upscale-anime');
        expect(
          hit.section(l10n),
          contains(ko ? '업스케일 › 애니' : 'Upscale › Anime'),
        );
      }
      final manga = searchSettings(
        ko ? '만화 업스케일' : 'Manga upscale',
        l10n,
      ).first;
      expect(manga.title(l10n), ko ? '만화 업스케일' : 'Manga upscale');
      expect(manga.extra, 'upscale-manga');
      final models = searchSettings(
        ko ? '모델 설정' : 'Model settings',
        l10n,
      ).first;
      expect(models.title(l10n), ko ? '모델 설정' : 'Model settings');
      expect(models.route, '/glitchModels');
      expect(models.section(l10n), contains(ko ? '모델 설정' : 'Model settings'));
      expect(
        searchSettings(ko ? '오버레이 통계' : 'Overlay stats', l10n).single.extra,
        'player',
      );
    }
  });

  test('Glitch settings are searchable in Korean and English at their actual routes', () {
    for (final l10n in [AppLocalizationsKo(), AppLocalizationsEn()]) {
      for (final entry in settingsIndexGlitch) {
        expect(
          searchSettings(
            entry.title(l10n),
            l10n,
          ).any((hit) => hit.route == entry.route),
          isTrue,
          reason: entry.title(l10n),
        );
      }
    }
    expect(
      searchSettings('시리즈별 글리치 설정 초기화', AppLocalizationsKo()).single.route,
      '/glitch',
    );
    expect(
      searchSettings('server token', AppLocalizationsEn()).single.route,
      '/glitchAssistant',
    );
    final sni = searchSettings('SNI', AppLocalizationsEn()).single;
    expect(sni.route, '/glitchSection');
    expect(sni.extra, 'network');
    for (final entry in settingsIndexGlitch) {
      if (entry.route == '/glitchSection') {
        final section = GlitchSectionGlitch.of(entry.extra! as String);
        expect(section, isNotNull, reason: '');
        expect(section!.children(), isNotEmpty);
      }
    }
  });
}
