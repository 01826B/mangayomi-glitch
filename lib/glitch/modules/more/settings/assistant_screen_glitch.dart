import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:mangayomi/utils/platform_utils.dart';

import 'assistant_admin_screen_glitch.dart';
import 'settings_link_glitch.dart';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/modules/manga/reader/remote_upscale_glitch.dart';
import 'package:mangayomi/glitch/services/cast/controller_glitch.dart';
import 'package:mangayomi/modules/more/widgets/list_tile_widget.dart';

class GlitchAssistantTile extends StatelessWidget {
  const GlitchAssistantTile({super.key});

  @override
  Widget build(BuildContext context) => ListTileWidget(
    title: context.koGlitch ? '글리치 어시스턴트' : 'Glitch Assistant',
    icon: Symbols.dns_rounded,
    onTap: () => context.push('/glitchAssistant'),
  );
}

class GlitchAssistantScreen extends StatelessWidget {
  const GlitchAssistantScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ko = context.koGlitch;
    return Scaffold(
      appBar: AppBar(title: Text(ko ? '글리치 어시스턴트' : 'Glitch Assistant')),
      body: SingleChildScrollView(
        padding: pageInsets(context),
        child: Column(
          children: [
            ShioriSettingsGroup(
              title: ko ? '연결' : 'Connection',
              children: [
                const RemoteUpscaleServerTilesGlitch(),
                ShioriSettingRow(
                  title: ko ? '서버 관리' : 'Server management',
                  trailing: const Icon(Symbols.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AssistantAdminScreenGlitch(),
                    ),
                  ),
                ),
              ],
            ),
            ShioriSettingsGroup(
              title: ko ? '사용하는 기능' : 'Used by',
              footer: ko ? '각 기능의 글리치 어시스턴트 설정은 해당 기능 화면에 있습니다.' : 'Each feature keeps its Glitch Assistant settings on its own page.',
              children: [
                GlitchSettingsLinkRowGlitch(
                  section: 'upscale-manga',
                  title: ko ? '업스케일' : 'Upscale',
                ),
                GlitchSettingsLinkRowGlitch(
                  section: 'translate',
                  title: ko ? '번역' : 'Translation',
                ),
                GlitchSettingsLinkRowGlitch(
                  section: 'downloads',
                  title: ko ? '다운로드' : 'Downloads',
                ),
                if (castSupportedGlitch)
                  GlitchSettingsLinkRowGlitch(
                    section: 'cast',
                    title: ko ? '크롬캐스트' : 'Chromecast',
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
