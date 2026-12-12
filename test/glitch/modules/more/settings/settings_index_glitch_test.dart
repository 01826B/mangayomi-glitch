import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/l10n/generated/app_localizations_ko.dart';
import 'package:mangayomi/glitch/modules/more/settings/settings_index_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/settings_screen_glitch.dart';
import 'package:mangayomi/modules/more/settings/settings_index.dart';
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
        ko ? '업스케일 모델 관리' : 'Manage upscale models',
        l10n,
      ).first;
      expect(models.title(l10n), ko ? '업스케일 모델 관리' : 'Manage upscale models');
      expect(models.route, '/glitchModels');
      expect(
        models.section(l10n),
        contains(ko ? '업스케일 › 만화' : 'Upscale › Manga'),
      );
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

  test('rows moved to the feature homes open their new targets', () {
    for (final l10n in [AppLocalizationsKo(), AppLocalizationsEn()]) {
      final ko = l10n.localeName.startsWith('ko');
      SettingsEntry entry(String koTitle, String enTitle) => settingsIndexGlitch
          .singleWhere((e) => e.title(l10n) == (ko ? koTitle : enTitle));
      for (final (k, e, target) in const [
        ('업스케일 모델', 'Upscale model', 'upscale-manga'),
        ('결과 형식', 'Result format', 'upscale-manga'),
        (
          '이 기기의 동시 요청 수',
          'Concurrent requests from this device',
          'upscale-manga',
        ),
        ('처리 장치', 'Run on', 'upscale-manga'),
        ('업스케일 서버 설정', 'Upscale server settings', 'upscale-manga'),
        ('어시스턴트 번역 모델', 'Assistant translation models', 'translate'),
        ('서버 AI API', 'Server AI API', 'translate'),
        ('기기 글자 인식 모델', 'On-device recognition model', 'translate'),
        ('NPU 준비', 'NPU preparation', 'translate'),
        ('어시스턴트 글자 인식', 'Assistant OCR', 'translate'),
        ('어시스턴트 번역 지침', 'Assistant translation instructions', 'translate'),
        ('어시스턴트 저장 번역', 'Assistant stored translations', 'translate'),
      ]) {
        final hit = entry(k, e);
        expect(hit.route, '/glitchSection', reason: e);
        expect(hit.extra, target, reason: e);
      }
      final server = entry('서버 관리', 'Server management');
      expect(server.route, '/glitchAssistant');
      expect(
        settingsIndexGlitch.where(
          (e) => e.title(l10n) == (ko ? '원격 설정' : 'Remote settings'),
        ),
        isEmpty,
      );
      expect(
        entry('AI API', 'AI API').section(l10n),
        ko ? '글리치 › 번역 › AI API' : 'Glitch › Translation › AI API',
      );
    }
  });
}
