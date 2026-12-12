import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/glitch/modules/reader_common/translation_summary_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/modules/main_view/menu_always_glitch.dart';
import 'package:mangayomi/glitch/providers/chrome_options_glitch.dart';
import 'package:mangayomi/glitch/utils/duo_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/fit_resize_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/upscale_glitch.dart';
import 'package:mangayomi/glitch/modules/manga/reader/page_translate_overlay_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/settings_link_glitch.dart';
import 'package:mangayomi/glitch/modules/more/settings/general/widgets/reader_keys_tile_glitch.dart';

class MangaReaderSettingsGlitch extends StatelessWidget {
  const MangaReaderSettingsGlitch({
    super.key,
    this.mangaId,
    this.chapter,
    this.page = 0,
  });
  final int? mangaId;
  final Chapter? chapter;
  final int page;

  @override
  Widget build(BuildContext context) {
    final ko = context.koGlitch;
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.all(ShioriSpace.s12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ShioriSettingsGroup(
              title: ko ? '업스케일' : 'Upscale',
              children: [
                MangaUpscaleTileGlitch(mangaId: mangaId),
                GlitchSettingsLinkRowGlitch(
                  section: 'upscale-manga',
                  title: ko ? '업스케일 설정' : 'Upscale settings',
                  subtitle: ko ? '모든 작품에 적용' : 'For every series',
                  icon: Symbols.tune_rounded,
                ),
              ],
            ),
            ShioriSettingsGroup(
              title: ko ? '번역' : 'Translation',
              children: [
                PageTranslateTilesGlitch(
                  mangaId: mangaId,
                  summary: TranslationSummaryTileGlitch(
                    chapter: chapter,
                    page: page,
                    novel: false,
                  ),
                ),
              ],
            ),
            ShioriSettingsGroup(
              title: ko ? '표시·입력' : 'Display & input',
              children: [
                const FitResizeTileGlitch(),
                if (DuoGlitch.current)
                  const ChromeOptionTileGlitch(
                    ChromeOptionGlitch.duoReaderRail,
                  ),
                if (Platform.isAndroid) const ReaderKeysTilesGlitch(),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
