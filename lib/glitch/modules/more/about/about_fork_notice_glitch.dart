import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:url_launcher/url_launcher.dart';

const glitchDiscordUrl = 'https://discord.gg/Wr2nbU7Aza';

class AboutForkNoticeGlitch extends StatelessWidget {
  const AboutForkNoticeGlitch({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ShioriSpace.s24),
      child: Column(
        children: [
          Text(
            context.koGlitch
                ? 'Mangayomi를 기반으로 수정한 비공식 포크입니다. 원본 Mangayomi 프로젝트와 별도로 개발·배포됩니다.'
                : 'This is an unofficial fork based on Mangayomi. It is developed and distributed independently of the original Mangayomi project.',
            textAlign: TextAlign.center,
            style: context.shiori.caption,
          ),
          const SizedBox(height: ShioriSpace.s8),
          ShioriButton.quiet(
            key: const ValueKey('glitch-discord'),
            onPressed: () => launchUrl(
              Uri.parse(glitchDiscordUrl),
              mode: LaunchMode.externalApplication,
            ),
            icon: FontAwesomeIcons.discord.data,
            label: 'Discord',
          ),
        ],
      ),
    );
  }
}
